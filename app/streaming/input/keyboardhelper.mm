#import "keyboardxpc.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ServiceManagement/ServiceManagement.h>

#include "keyboardhelper.h"
#include "keyboardleasepolicy.h"

#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <mutex>
#include <unistd.h>

// Distributed notifications require selector-based observation. This hint
// can only stop a session. It never authorizes capture or resumption.
@interface MLKeyboardLockObserver : NSObject
@property (copy) void (^pause)(NSNotification*);
- (void)locked:(NSNotification*)note;
@end

@implementation MLKeyboardLockObserver
- (void)locked:(NSNotification*)note
{
    self.pause(note);
}
#if !__has_feature(objc_arc)
- (void)dealloc
{
    [_pause release];
    [super dealloc];
}
#endif
@end

namespace MacKeyboard {
namespace {

static NSString* const Plist = @"io.github.gitgen-d.moonlight.keyboard.plist";

static bool packaged()
{
    NSString* contents = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents"];
    auto* files = [NSFileManager defaultManager];
    return [files fileExistsAtPath:[contents stringByAppendingPathComponent:
                [@"Library/LaunchDaemons/" stringByAppendingString:Plist]]] &&
           [files isExecutableFileAtPath:[contents stringByAppendingPathComponent:
                [@"Library/LaunchServices/" stringByAppendingString:IPC::ServiceID]]];
}

static bool signedPair()
{
    NSString* rule = IPC::peerRule(IPC::AppID, IPC::ServiceID);
    if (!rule) return false;
    NSURL* path = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:
        [@"Contents/Library/LaunchServices/" stringByAppendingString:IPC::ServiceID]];
    SecStaticCodeRef code = nullptr;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)path, kSecCSDefaultFlags, &code)
        != errSecSuccess) return false;
    const bool ok = IPC::matches(code, rule);
    CFRelease(code);
    return ok;
}

static bool interactiveSession()
{
    CFDictionaryRef session = CGSessionCopyCurrentDictionary();
    if (!session) return false;
    NSDictionary* info = (__bridge NSDictionary*)session;
    // Check the live GUI session even if the workspace notifications were
    // missed. The screen-lock hint supplements the workspace/session checks.
    const bool ok = [info[(__bridge NSString*)kCGSessionOnConsoleKey] boolValue] &&
                    [info[(__bridge NSString*)kCGSessionLoginDoneKey] boolValue] &&
                    ![info[@"CGSSessionScreenIsLocked"] boolValue];
    CFRelease(session);
    return ok;
}

// Only the inbox crosses XPC queues. Pending reply blocks never hold a
// pointer to a stream, a widget or its owner, even after a late invalidation.
struct Inbox {
    std::mutex mutex;
    std::condition_variable opened;
    Result result = Result::HelperDisconnected;
    std::array<uint8_t, IPC::MaxBytes> bytes{};
    size_t size = 0;
    bool answered = false;
    bool ready = false;
    bool closed = false;

    void end(Result why)
    {
        std::lock_guard<std::mutex> lock(mutex);
        if (closed) return;
        result = why;
        closed = true;
        size = 0;
        opened.notify_one();
    }
};
} // namespace

HelperStatus helperStatus()
{
    @autoreleasepool {
        if (@available(macOS 13.0, *)) {
            if (!packaged()) return HelperStatus::Unavailable;
            if (!signedPair()) return HelperStatus::Untrusted;
            switch ([SMAppService daemonServiceWithPlistName:Plist].status) {
                case SMAppServiceStatusNotRegistered: return HelperStatus::NotRegistered;
                case SMAppServiceStatusRequiresApproval: return HelperStatus::Approval;
                case SMAppServiceStatusEnabled: return HelperStatus::Enabled;
                case SMAppServiceStatusNotFound: return HelperStatus::Unavailable;
                default: return HelperStatus::Error;
            }
        }
        return HelperStatus::Unsupported;
    }
}

bool registerHelper()
{
    @autoreleasepool {
        if (@available(macOS 13.0, *)) {
            if (helperStatus() != HelperStatus::NotRegistered) return false;
            NSError* error = nil;
            return [[SMAppService daemonServiceWithPlistName:Plist] registerAndReturnError:&error];
        }
        return false;
    }
}

bool unregisterHelper()
{
    @autoreleasepool {
        if (@available(macOS 13.0, *)) {
            const auto status = helperStatus();
            if (status != HelperStatus::Enabled && status != HelperStatus::Approval) return false;
            NSError* error = nil;
            return [[SMAppService daemonServiceWithPlistName:Plist] unregisterAndReturnError:&error];
        }
        return false;
    }
}

void openHelperSettings()
{
    if (@available(macOS 13.0, *)) [SMAppService openSystemSettingsLoginItems];
}

struct KeyboardSource::State {
    std::shared_ptr<Inbox> inbox = std::make_shared<Inbox>();
    std::function<void(unsigned, bool)> sink;
    NSXPCConnection* link = nil;
    NSMutableArray* observers = nil;
    MLKeyboardLockObserver* lockObserver = nil;
    Capture direct;
    uint64_t checkAt = 0;
    uint64_t lastReply = 0;
    bool probe = false;

    ~State()
    {
        @autoreleasepool {
            inbox->end(Result::HelperDisconnected);
            [link invalidate];
            for (id observer in observers) {
                [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:observer];
            }
            if (lockObserver) [[NSDistributedNotificationCenter defaultCenter] removeObserver:lockObserver];
#if !__has_feature(objc_arc)
            [lockObserver release];
            [link release];
            [observers release];
#endif
        }
    }

    void watchSession()
    {
        auto box = inbox;
        void (^pause)(NSNotification*) = ^(NSNotification*) { box->end(Result::HelperDenied); };
        NSNotificationCenter* center = NSWorkspace.sharedWorkspace.notificationCenter;
        observers = [[NSMutableArray alloc] init];
        for (NSString* name in @[NSWorkspaceSessionDidResignActiveNotification,
                                 NSWorkspaceScreensDidSleepNotification, NSWorkspaceWillSleepNotification]) {
            [observers addObject:[center addObserverForName:name object:nil queue:nil usingBlock:pause]];
        }
        lockObserver = [[MLKeyboardLockObserver alloc] init];
        lockObserver.pause = pause;
        [[NSDistributedNotificationCenter defaultCenter]
            addObserver:lockObserver selector:@selector(locked:) name:@"com.apple.screenIsLocked"
            object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    }

    Result connect(const std::string& idValue, const std::string& attachment)
    {
        if (@available(macOS 13.0, *)) {
            NSString* rule = IPC::peerRule(IPC::AppID, IPC::ServiceID);
            if (!rule) return Result::HelperDenied;
            link = [[NSXPCConnection alloc] initWithMachServiceName:IPC::ServiceID
                                                             options:NSXPCConnectionPrivileged];
            [link setCodeSigningRequirement:rule];
            link.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(MLKeyboardService)];
            auto box = inbox;
            link.interruptionHandler = ^{ box->end(Result::HelperDisconnected); };
            link.invalidationHandler = ^{ box->end(Result::HelperDisconnected); };
            [link resume];
            id<MLKeyboardService> service = [link remoteObjectProxyWithErrorHandler:^(NSError*) {
                box->end(Result::HelperDenied);
            }];
            [service claim:[NSString stringWithUTF8String:attachment.c_str()]
                 selection:[NSString stringWithUTF8String:idValue.c_str()]
                     probe:probe version:IPC::Version reply:^(int32_t raw) {
                std::lock_guard<std::mutex> lock(box->mutex);
                if (box->closed) return;
                box->result = IPC::decode(raw);
                box->answered = true;
                box->opened.notify_one();
            }];
            // Only initial setup waits. No synchronous XPC from the SDL loop.
            std::unique_lock<std::mutex> lock(box->mutex);
            if (!box->opened.wait_for(lock, std::chrono::milliseconds(1800), [&] {
                return box->closed || box->answered;
            })) return Result::HelperDisconnected;
            return box->result;
        }
        return Result::HelperDenied;
    }

    void read()
    {
        auto box = inbox;
        id<MLKeyboardService> service = [link remoteObjectProxyWithErrorHandler:^(NSError*) {
            box->end(Result::HelperDisconnected);
        }];
        [service nextBatch:^(int32_t raw, NSData* data) {
            const Result status = IPC::decode(raw);
            if (status != Result::Active) {
                box->end(status);
                return;
            }
            if (!data || data.length > IPC::MaxBytes || data.length % 2) {
                box->end(Result::HelperError);
                return;
            }
            std::lock_guard<std::mutex> lock(box->mutex);
            if (box->closed) return;
            box->size = data.length;
            if (box->size) std::memcpy(box->bytes.data(), data.bytes, box->size);
            box->ready = true;
        }];
    }

    Result pump()
    {
        auto now = IPC::now();
        if (now - lastReply >= 1800) return Result::HelperDisconnected;
        if (now >= checkAt) {
            if (!interactiveSession()) return Result::HelperDenied;
            if (!hasPermission()) return Result::Permission;
            checkAt = now + 250;
        }
        std::array<uint8_t, IPC::MaxBytes> batch;
        size_t size = 0;
        {
            std::lock_guard<std::mutex> lock(inbox->mutex);
            if (inbox->closed) return inbox->result;
            if (link) {
                if (!inbox->ready) return Result::Active;
                size = inbox->size;
                std::memcpy(batch.data(), inbox->bytes.data(), size);
                inbox->ready = false;
            }
        }
        lastReply = now;
        if (!link) return direct.pump() ? Result::Active : Result::Missing;
        for (size_t i = 0; i < size; i += 2) {
            if (batch[i + 1] > 1 || (probe && (size != 2 || batch[i] || batch[1] != 1)))
                return Result::HelperError;
            sink(batch[i], batch[i + 1] != 0);
        }
        if (!probe || !size) read();
        return Result::Active;
    }
};

KeyboardSource::KeyboardSource() = default;
KeyboardSource::~KeyboardSource() = default;

Result KeyboardSource::open(const std::string& idValue, const std::string& attachment, bool probe,
                            std::function<void(unsigned, bool)> sink)
{
    @autoreleasepool {
        close();
        if (geteuid() == 0 || !sink || !LeasePolicy::validRequest(attachment, idValue) ||
            !interactiveSession()) return Result::HelperDenied;
        if (!hasPermission()) return Result::Permission;
        auto state = std::make_unique<State>();
        state->probe = probe;
        state->watchSession();
        const auto status = helperStatus();
        if (status == HelperStatus::Enabled) {
            const auto result = state->connect(idValue, attachment);
            if (result != Result::Active) return result;
            state->sink = std::move(sink);
            state->read();
        }
        else if (status == HelperStatus::NotRegistered || status == HelperStatus::Unsupported ||
                 status == HelperStatus::Untrusted || status == HelperStatus::Unavailable) {
            // Retain the ordinary, unprivileged exclusive open for local
            // builds. Never substitute a shared device or fall back after
            // an XPC failure, a denied approval or an interrupted connection.
            const auto result = state->direct.open(idValue, std::move(sink), attachment);
            if (result != Result::Active) return result;
        }
        else return Result::HelperDenied;
        state->lastReply = IPC::now();
        m_State = std::move(state);
        return Result::Active;
    }
}

Result KeyboardSource::pump()
{
    @autoreleasepool {
        return m_State ? m_State->pump() : Result::HelperDisconnected;
    }
}

void KeyboardSource::close()
{
    m_State.reset();
}
} // namespace MacKeyboard
