#import "keyboardxpc.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ServiceManagement/ServiceManagement.h>

#include "keyboardhelper.h"
#include "keyboardleasepolicy.h"

#include <array>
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

static bool signedPair(NSString* rule)
{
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
    }
};
} // namespace

static HelperStatus inspectHelper(NSString* rule)
{
    @autoreleasepool {
        if (@available(macOS 13.0, *)) {
            if (!packaged()) return HelperStatus::Unavailable;
            if (!signedPair(rule)) return HelperStatus::Untrusted;
            switch ([SMAppService daemonServiceWithPlistName:Plist].status) {
                case SMAppServiceStatusNotRegistered: return HelperStatus::NotRegistered;
                case SMAppServiceStatusRequiresApproval: return HelperStatus::Approval;
                case SMAppServiceStatusEnabled: return HelperStatus::Enabled;
                case SMAppServiceStatusNotFound: return HelperStatus::NotFound;
                default: return HelperStatus::Error;
            }
        }
        return HelperStatus::Unsupported;
    }
}

HelperStatus helperStatus()
{
    @autoreleasepool {
        return inspectHelper(IPC::peerRule(IPC::AppID, IPC::ServiceID));
    }
}

bool registerHelper()
{
    @autoreleasepool {
        if (@available(macOS 13.0, *)) {
            // A first lookup may find no service record even with a valid
            // package. Only an explicit request may try to register it.
            const auto status = helperStatus();
            if (status != HelperStatus::NotRegistered && status != HelperStatus::NotFound) return false;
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

void revealHelper()
{
    @autoreleasepool {
        if (!packaged() || !signedPair(IPC::peerRule(IPC::AppID, IPC::ServiceID))) return;
        NSURL* url = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:
            [@"Contents/Library/LaunchServices/" stringByAppendingString:IPC::ServiceID]];
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
    }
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
    bool connecting = false;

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

    Result connect(const std::string& idValue, const std::string& attachment, NSString* rule)
    {
        if (@available(macOS 13.0, *)) {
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
            }];
            connecting = true;
            return Result::Connecting;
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
        const auto now = IPC::now();
        if (now - lastReply >= 1800) return Result::HelperDisconnected;
        if (now >= checkAt) {
            if (!interactiveSession()) return Result::HelperDenied;
            if (!hasPermission()) return Result::Permission;
            checkAt = now + 250;
        }
        if (connecting) {
            // Never wait on the GUI or SDL thread for launchd or a TCC decision.
            {
                std::lock_guard<std::mutex> lock(inbox->mutex);
                if (inbox->closed) return inbox->result;
                if (!inbox->answered) return Result::Connecting;
                if (inbox->result != Result::Active) return inbox->result;
            }
            connecting = false;
            lastReply = now;
            read();
            // Let the caller enable the route before delivering any events.
            return Result::Active;
        }

        if (!link) {
            const auto status = direct.pump();
            if (status != Result::Active) return status;
        }
        std::array<uint8_t, IPC::MaxBytes> batch;
        size_t size = 0;
        {
            std::lock_guard<std::mutex> lock(inbox->mutex);
            if (inbox->closed) return inbox->result;
            if (link && !inbox->ready) return Result::Active;
            size = inbox->size;
            std::memcpy(batch.data(), inbox->bytes.data(), size);
            inbox->size = 0;
            inbox->ready = false;
        }
        lastReply = now;
        if (size) {
            // A delayed lock notification or a change since the idle poll
            // must not release a queued batch into the old remote session.
            if (!interactiveSession()) return Result::HelperDenied;
            if (!hasPermission()) return Result::Permission;
            for (size_t i = 0; i < size; i += 2) {
                if (batch[i + 1] > 1 || (probe ? size != 2 || batch[i] || batch[1] != 1
                                               : batch[i] < 4 || batch[i] > 0xe7))
                    return Result::HelperError;
            }
            for (size_t i = 0; i < size; i += 2) {
                {
                    std::lock_guard<std::mutex> lock(inbox->mutex);
                    if (inbox->closed) return inbox->result;
                }
                sink(batch[i], batch[i + 1] != 0);
            }
        }
        if (link && (!probe || !size)) read();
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
        NSString* rule = IPC::peerRule(IPC::AppID, IPC::ServiceID);
        const auto status = inspectHelper(rule);
        if (status == HelperStatus::Enabled) {
            const auto result = state->connect(idValue, attachment, rule);
            if (result != Result::Connecting) return result;
        }
        else if (status == HelperStatus::NotRegistered || status == HelperStatus::NotFound ||
                 status == HelperStatus::Unsupported ||
                 status == HelperStatus::Untrusted || status == HelperStatus::Unavailable) {
            // Retain the ordinary, unprivileged exclusive open for local
            // builds. Never substitute a shared device or fall back after
            // an XPC failure, a denied approval or an interrupted connection.
            auto box = state->inbox;
            const auto result = state->direct.open(idValue, [box, probe](unsigned usage, bool down) {
                std::lock_guard<std::mutex> lock(box->mutex);
                if (box->closed || (probe && (!down || box->size))) return;
                if (box->size >= IPC::MaxBytes) {
                    box->closed = true;
                    box->result = Result::Error;
                    return;
                }
                box->bytes[box->size++] = probe ? 0 : static_cast<uint8_t>(usage);
                box->bytes[box->size++] = down ? 1 : 0;
            }, attachment);
            if (result != Result::Active) return result;
        }
        else return Result::HelperDenied;
        state->sink = std::move(sink);
        state->lastReply = IPC::now();
        m_State = std::move(state);
        return m_State->connecting ? Result::Connecting : Result::Active;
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
