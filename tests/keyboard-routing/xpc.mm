#import "../../app/streaming/input/keyboardxpc.h"

#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <dispatch/dispatch.h>

#include <cstdio>
#include <cstdlib>

using MacKeyboard::Result;
namespace IPC = MacKeyboard::IPC;

static void check(bool ok, const char* message)
{
    if (!ok) {
        std::fprintf(stderr, "XPC test failed: %s\n", message);
        std::exit(1);
    }
}

static void verifyRequirements()
{
    check(!IPC::requirement(IPC::AppID, @"SHORT"), "short team ID");
    check(!IPC::requirement(IPC::ServiceID, @"ABCDEFGHI!"), "invalid team ID");
    check(!IPC::peerRule(IPC::AppID, IPC::ServiceID) &&
          !IPC::peerRule(IPC::ServiceID, IPC::AppID), "unsigned test process trusted");

    SecCodeRef selfCode = nullptr;
    check(SecCodeCopySelf(kSecCSDefaultFlags, &selfCode) == errSecSuccess && selfCode, "current code");
    for (NSString* identifier in @[IPC::AppID, IPC::ServiceID]) {
        NSString* rule = IPC::requirement(identifier, @"A123456789");
        SecRequirementRef requirement = nullptr;
        check(rule && SecRequirementCreateWithString((__bridge CFStringRef)rule, kSecCSDefaultFlags,
                                                     &requirement) == errSecSuccess && requirement,
              "invalid code requirement syntax");
        check(SecCodeCheckValidity(selfCode, kSecCSDefaultFlags, requirement) != errSecSuccess,
              "test executable matched a protected identity");
        CFRelease(requirement);
    }
    CFRelease(selfCode);
}

// In-process fixture only. No Mach service name, device handle or real input.
static NSString* const Attachment = @"attach:12345678-1234-4234-8234-123456789abc:17";

@interface ProbeFixture : NSObject <NSXPCListenerDelegate, MLKeyboardService>
@property (strong) NSXPCConnection* accepted;
@end

@implementation ProbeFixture

- (BOOL)listener:(NSXPCListener*)listener shouldAcceptNewConnection:(NSXPCConnection*)connection
{
    (void)listener;
    self.accepted = connection;
    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(MLKeyboardService)];
    connection.exportedObject = self;
    [connection resume];
    return YES;
}

- (void)claim:(NSString*)attachment selection:(NSString*)selection probe:(BOOL)probe
      version:(uint32_t)version reply:(void (^)(int32_t))reply
{
    bool approved = version == IPC::Version && probe &&
                    [attachment isEqualToString:Attachment] && [selection isEqualToString:Attachment];
    reply(static_cast<int32_t>(approved ? Result::Active : Result::HelperDenied));
}

- (void)nextBatch:(void (^)(int32_t, NSData*))reply
{
    const uint8_t marker[] = {0, 1};
    reply(static_cast<int32_t>(Result::Active), [NSData dataWithBytes:marker length:sizeof(marker)]);
}

@end

static void waitForReply(dispatch_semaphore_t completed)
{
    check(dispatch_semaphore_wait(completed, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0,
          "connection or reply timed out");
}

int main()
{
    @autoreleasepool {
        verifyRequirements();

        ProbeFixture* fixture = [ProbeFixture new];
        NSXPCListener* listener = [NSXPCListener anonymousListener];
        listener.delegate = fixture;
        [listener resume];
        NSXPCConnection* client = [[NSXPCConnection alloc] initWithListenerEndpoint:listener.endpoint];
        client.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(MLKeyboardService)];
        [client resume];
        id<MLKeyboardService> service = [client remoteObjectProxyWithErrorHandler:^(NSError*) {
            check(false, "fixture transport error");
        }];

        dispatch_semaphore_t completed = dispatch_semaphore_create(0);
        [service claim:Attachment selection:Attachment probe:YES version:IPC::Version + 1 reply:^(int32_t code) {
            check(IPC::decode(code) == Result::HelperDenied, "wrong protocol version");
            dispatch_semaphore_signal(completed);
        }];
        waitForReply(completed);
        [service claim:Attachment selection:Attachment probe:YES version:IPC::Version reply:^(int32_t code) {
            check(IPC::decode(code) == Result::Active, "probe claim");
            dispatch_semaphore_signal(completed);
        }];
        waitForReply(completed);
        [service nextBatch:^(int32_t code, NSData* data) {
            check(IPC::decode(code) == Result::Active && data.length == 2 &&
                  data.length <= IPC::MaxBytes, "probe response shape");
            const uint8_t* bytes = static_cast<const uint8_t*>(data.bytes);
            check(bytes[0] == 0 && bytes[1] == 1, "anonymous probe marker");
            dispatch_semaphore_signal(completed);
        }];
        waitForReply(completed);

        [client invalidate];
        [fixture.accepted invalidate];
        fixture.accepted = nil;
        [listener invalidate];
        std::puts("Anonymous XPC and signing checks passed");
    }
}
