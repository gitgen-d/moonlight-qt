// Exercise the real session in-process. No daemon registration, HID or XPC
// connection is involved. Test doubles exist only in this translation unit.
#import "../../app/streaming/input/keyboardxpc.h"
#import <SystemConfiguration/SystemConfiguration.h>
#include "../../app/streaming/input/keyboardleasepolicy.h"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <unistd.h>

static uid_t testUID = 501;
static uint64_t testTime = 1000;
static bool permission = true;

static CFStringRef testConsoleUser(SCDynamicStoreRef, uid_t* uid, gid_t*)
{
    *uid = testUID;
    return CFStringCreateCopy(nullptr, CFSTR("fixture"));
}

namespace MacKeyboard::IPC {
static uint64_t testNow() { return testTime; }
}

#define main unusedDaemonMain
#define SCDynamicStoreCopyConsoleUser testConsoleUser
#define now() testNow()
#import "../../app/streaming/input/keyboarddaemon.mm"
#undef now
#undef SCDynamicStoreCopyConsoleUser
#undef main

static void verifySession(bool ok, const char* message)
{
    if (!ok) {
        std::fprintf(stderr, "Helper session test failed: %s\n", message);
        std::exit(1);
    }
}

namespace MacKeyboard {
static std::map<std::string, std::function<void(unsigned, bool)>> fixtures;

bool hasPermission() { return permission; }

struct Capture::State { std::string attachment; };
Capture::Capture() = default;
Capture::~Capture() { close(); }

Result Capture::open(const std::string& id, std::function<void(unsigned, bool)> callback,
                     const std::string& attachment)
{
    verifySession(id == attachment && !m_State, "unexpected attachment");
    verifySession(fixtures.emplace(attachment, callback).second, "attempted duplicate device open");
    m_State = std::make_shared<State>();
    m_State->attachment = attachment;
    return Result::Active;
}

Result Capture::pump() { return m_State ? Result::Active : Result::Missing; }

void Capture::close()
{
    if (m_State) {
        fixtures.erase(m_State->attachment);
        m_State.reset();
    }
}
} // namespace MacKeyboard

static void waitUntil(bool (^done)())
{
    NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!done()) {
        verifySession(deadline.timeIntervalSinceNow > 0, "missing session reply");
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                              beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
    }
}

static MLKeyboardSession* claim(NSString* board, BOOL probe, Result expected)
{
    MLKeyboardSession* session = [[MLKeyboardSession alloc] initWithUser:501];
    __block bool done = false;
    [session claim:board selection:board probe:probe version:IPC::Version reply:^(int32_t code) {
        verifySession(IPC::decode(code) == expected, "claim result");
        done = true;
    }];
    waitUntil(^bool(void) { return done; });
    return session;
}

static NSData* batch(MLKeyboardSession* session, Result expected, dispatch_block_t pending = nil)
{
    __block NSData* reply = nil;
    [session nextBatch:^(int32_t code, NSData* bytes) {
        verifySession(IPC::decode(code) == expected, "batch result");
        reply = bytes;
    }];
    if (pending) dispatch_async(dispatch_get_main_queue(), pending);
    waitUntil(^bool(void) { return reply != nil; });
    return reply;
}

static void expectPair(MLKeyboardSession* session, uint8_t usage, uint8_t state)
{
    const uint8_t pair[] = {usage, state};
    NSData* bytes = batch(session, Result::Active);
    verifySession([bytes isEqualToData:[NSData dataWithBytes:pair length:sizeof(pair)]], "unexpected payload");
}

int main()
{
    @autoreleasepool {
        NSString* a = @"attach:12345678-1234-4234-8234-123456789abc:11";
        NSString* b = @"attach:12345678-1234-4234-8234-123456789abc:22";
        permission = false;
        claim(a, NO, Result::HelperPermission);
        permission = true;
        MLKeyboardSession* first = claim(a, NO, Result::Active);
        MLKeyboardSession* second = claim(b, NO, Result::Active);
        claim(a, YES, Result::Busy);
        verifySession(fixtures.size() == 2 && activeSessions == 2, "duplicate lease");
        fixtures.at(a.UTF8String)(4, true);
        fixtures.at(b.UTF8String)(5, true);
        expectPair(second, 5, 1);
        expectPair(first, 4, 1);
        [second stop:Result::HelperDisconnected];
        [second stop:Result::HelperDisconnected];
        verifySession(fixtures.size() == 1 && activeSessions == 1, "idempotent teardown");

        // Identification closes after its first reply and discloses no usage.
        MLKeyboardSession* probe = claim(b, YES, Result::Active);
        fixtures.at(b.UTF8String)(7, false);
        fixtures.at(b.UTF8String)(8, true);
        fixtures.at(b.UTF8String)(9, true);
        expectPair(probe, 0, 1);
        verifySession(!fixtures.count(b.UTF8String), "probe left device open");

        // Switch users after a previous successful poll. Nothing queued before
        // the switch may escape on the next reply, even in the same tick.
        NSData* withheld = batch(first, Result::HelperDenied, ^{
            fixtures.at(a.UTF8String)(4, false);
            testUID = 502;
            [first poll];
        });
        verifySession(withheld.length == 0, "stale console input");
        claim(a, NO, Result::HelperDenied);
        testUID = 501;

        MLKeyboardSession* revoked = claim(a, NO, Result::Active);
        withheld = batch(revoked, Result::HelperPermission, ^{
            fixtures.at(a.UTF8String)(6, true);
            permission = false;
            [revoked poll];
        });
        verifySession(withheld.length == 0, "input after permission loss");
        permission = true;

        MLKeyboardSession* expired = claim(a, NO, Result::Active);
        testTime += 2000;
        verifySession(batch(expired, Result::HelperDisconnected).length == 0, "expired lease");
        verifySession(fixtures.empty() && !activeSessions, "unreleased session");
        std::puts("Keyboard helper session checks passed");
    }
}
