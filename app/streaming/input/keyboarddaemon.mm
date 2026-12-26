// On-demand launch daemon. No Qt, network, file paths or user preferences.
// All HID lifetimes and the process-wide device reservations live on the main
// run loop. XPC delivers messages on its own queues.
#import "keyboardxpc.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <os/log.h>
#include "keyboardleasepolicy.h"
#include <unistd.h>

using namespace MacKeyboard;
using Reply = void (^)(int32_t, NSData*);

static LeasePolicy leases;
static uint64_t nextToken;
static unsigned activeSessions;
static uint64_t lastUse;

static uid_t consoleUser()
{
    uid_t uid = 0;
    CFStringRef name = SCDynamicStoreCopyConsoleUser(nullptr, &uid, nullptr);
    if (!name) return 0;
    CFRelease(name);
    return uid;
}

static std::string identifier(NSString* value)
{
    if (![value isKindOfClass:NSString.class] || value.length > 68) return {};
    NSData* data = [value dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:NO];
    if (!data.length) return {};
    // Preserve embedded NUL bytes for the strict parser to reject.
    return std::string((const char*)data.bytes, data.length);
}

@interface MLKeyboardSession : NSObject <MLKeyboardService>
- (instancetype)initWithUser:(uid_t)uid;
- (void)stop:(Result)reason;
@end

@implementation MLKeyboardSession {
    uid_t _uid;
    uint64_t _token;
    bool _claimed;
    bool _closed;
    bool _probe;
    bool _overflow;
    Capture _device;
    NSTimer* _timer;
    Reply _read;
    uint64_t _deadline;
    uint64_t _checkAt;
    NSMutableData* _bytes;
    Result _reason;
}

- (instancetype)initWithUser:(uid_t)uid
{
    if ((self = [super init])) {
        _uid = uid;
        _reason = Result::HelperDisconnected;
    }
    return self;
}

- (void)stop:(Result)reason
{
    if (_closed) return;
    _closed = true;
    _reason = reason;
    const bool activeProbe = _probe && _timer != nil;
    [_timer invalidate];
    _timer = nil;
    if (_token) {
        _device.close();
        if (activeProbe) os_log(OS_LOG_DEFAULT, "Keyboard probe: exclusive devices closed");
        leases.release(_token);
        _token = 0;
        --activeSessions;
        lastUse = IPC::now();
    }
    _bytes = nil;
    Reply read = _read;
    _read = nil;
    if (read) read(static_cast<int32_t>(reason), [NSData data]);
}

- (void)append:(unsigned)usage down:(bool)down
{
    if (_closed || _overflow) return;
    if (_probe) {
        // A probe never sends any key, modifier or release information.
        if (!down || _bytes.length) return;
        usage = 0;
    }
    if (_bytes.length >= IPC::MaxBytes) {
        _overflow = true;
        return;
    }
    const uint8_t pair[] = {static_cast<uint8_t>(usage), static_cast<uint8_t>(down)};
    [_bytes appendBytes:pair length:sizeof(pair)];
}

- (void)poll
{
    const auto now = IPC::now();
    if (!leases.valid(_token, _uid, now)) {
        [self stop:Result::HelperDisconnected];
        return;
    }
    if (now >= _checkAt) {
        if (consoleUser() != _uid) {
            [self stop:Result::HelperDenied];
            return;
        }
        if (!hasPermission()) {
            [self stop:Result::HelperPermission];
            return;
        }
        _checkAt = now + 250;
    }
    const auto status = _device.pump();
    if (status != Result::Active) {
        [self stop:status];
        return;
    }
    if (_overflow) {
        [self stop:Result::HelperError];
        return;
    }
    // At most one bounded long poll pending per session. Without reads the
    // lease expires even if a client remains alive but stops pumping events.
    if (_read && (_bytes.length || now >= _deadline)) {
        // Never use the idle check's cached decision for a nonempty batch.
        if (_bytes.length) {
            if (!leases.valid(_token, consoleUser(), IPC::now())) {
                [self stop:Result::HelperDenied];
                return;
            }
            if (!hasPermission()) {
                [self stop:Result::HelperPermission];
                return;
            }
        }
        Reply read = _read;
        _read = nil;
        NSData* batch = [_bytes copy];
        [_bytes setLength:0];
        if (_probe && batch.length) [self stop:Result::HelperDisconnected];
        read(static_cast<int32_t>(Result::Active), batch);
    }
}

- (Result)begin:(NSString*)attachment selection:(NSString*)selection
          probe:(BOOL)probe version:(uint32_t)version
{
    if (_claimed || _closed || version != IPC::Version) return Result::HelperDenied;
    _claimed = true;
    const auto board = identifier(attachment);
    const auto requested = identifier(selection);
    const auto uid = consoleUser();
    if (!_uid || _uid != uid || !LeasePolicy::validRequest(board, requested) ||
        (probe && board != requested)) {
        return Result::HelperDenied;
    }
    if (!hasPermission()) return Result::HelperPermission;
    lastUse = IPC::now();
    const auto token = ++nextToken;
    if (!leases.acquire(token, _uid, uid, board, requested, probe, lastUse)) return Result::Busy;
    ++activeSessions;
    _token = token;
    _probe = probe;
    _bytes = [NSMutableData dataWithCapacity:IPC::MaxBytes];
    __weak MLKeyboardSession* weak = self;
    // Re-enumerate as an external USB keyboard. Both the selected identity
    // and exact attachment have to match, even when opening by serial.
    Result result = _device.open(requested, [weak](unsigned usage, bool down) {
        [weak append:usage down:down];
    }, board);
    if (result == Result::Permission) result = Result::HelperPermission;
    if (result != Result::Active) return result;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.002 repeats:YES block:^(NSTimer*) {
        [weak poll];
    }];
    // Only manual probes report their lifetime. Never log devices or events.
    if (_probe) os_log(OS_LOG_DEFAULT, "Keyboard probe: exclusive access acquired");
    return Result::Active;
}

- (void)claim:(NSString*)attachment selection:(NSString*)selection
        probe:(BOOL)probe version:(uint32_t)version reply:(void (^)(int32_t))reply
{
    dispatch_async(dispatch_get_main_queue(), ^{
        const Result result = [self begin:attachment selection:selection probe:probe version:version];
        if (result != Result::Active) [self stop:result];
        reply(static_cast<int32_t>(result));
    });
}

- (void)nextBatch:(Reply)reply
{
    dispatch_async(dispatch_get_main_queue(), ^{
        const auto now = IPC::now();
        if (!self->_token || self->_read ||
            !leases.renew(self->_token, consoleUser(), now)) {
            [self stop:Result::HelperDisconnected];
            reply(static_cast<int32_t>(self->_reason), [NSData data]);
            return;
        }
        self->_deadline = now + 250;
        self->_read = [reply copy];
        [self poll];
    });
}
@end

@interface MLKeyboardListener : NSObject <NSXPCListenerDelegate>
@end

@implementation MLKeyboardListener
- (BOOL)listener:(NSXPCListener*)listener shouldAcceptNewConnection:(NSXPCConnection*)connection
{
    (void)listener;
    const uid_t uid = connection.effectiveUserIdentifier;
    if (!uid || uid == (uid_t)-1 || uid != consoleUser()) return NO;
    MLKeyboardSession* session = [[MLKeyboardSession alloc] initWithUser:uid];
    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(MLKeyboardService)];
    connection.exportedObject = session;
    // Capture the session, not the connection. Closing is idempotent and
    // belongs on the same thread that opened and scheduled the HID device.
    void (^cleanup)(void) = ^{
        dispatch_async(dispatch_get_main_queue(), ^{ [session stop:Result::HelperDisconnected]; });
    };
    connection.interruptionHandler = cleanup;
    connection.invalidationHandler = cleanup;
    [connection resume];
    return YES;
}
@end

int main()
{
    @autoreleasepool {
        // No service at all without a valid vendor identity and a system
        // launch context. Never accept a bypass flag or a client-chosen team.
        NSString* rule = IPC::peerRule(IPC::ServiceID, IPC::AppID);
        if (!rule || geteuid() != 0) return 77;

        NSXPCListener* listener = [[NSXPCListener alloc] initWithMachServiceName:IPC::ServiceID];
        [listener setConnectionCodeSigningRequirement:rule];
        MLKeyboardListener* delegate __attribute__((objc_precise_lifetime)) = [MLKeyboardListener new];
        listener.delegate = delegate;
        lastUse = IPC::now();
        [NSTimer scheduledTimerWithTimeInterval:10 repeats:YES block:^(NSTimer*) {
            if (!activeSessions && IPC::now() - lastUse > 30000) CFRunLoopStop(CFRunLoopGetMain());
        }];
        [listener resume];
        CFRunLoopRun();
        [listener invalidate];
    }
    return 0;
}
