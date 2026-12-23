#pragma once

#import <Foundation/Foundation.h>
#import <Security/Security.h>

#include <mach/mach_time.h>
#include "mackeyboard.h"

// The interface accepts identifiers from a previously enumerated USB board.
// It cannot open paths, inject events, run commands or change system settings.
// Exactly one request/reply may be outstanding. A probe returns a boolean
// indication encoded as a single (0, 1) pair, never a keyboard usage.
@protocol MLKeyboardService
- (void)claim:(NSString*)attachment selection:(NSString*)selection
        probe:(BOOL)probe version:(uint32_t)version reply:(void (^)(int32_t))reply;
- (void)nextBatch:(void (^)(int32_t, NSData*))reply;
@end

namespace MacKeyboard::IPC {
constexpr uint32_t Version = 1;
constexpr NSUInteger MaxBytes = 256;
static NSString* const AppID = @"com.moonlight-stream.Moonlight";
static NSString* const ServiceID = @"io.github.gitgen-d.moonlight.keyboard";

inline uint64_t now()
{
    // Unlike a per-process uptime clock this includes system sleep.
    static const auto scale = [] {
        mach_timebase_info_data_t info{};
        mach_timebase_info(&info);
        return info;
    }();
    return static_cast<uint64_t>((__uint128_t)mach_continuous_time() * scale.numer /
                                 scale.denom / 1000000);
}

inline NSString* requirement(NSString* identifier, NSString* team)
{
    // No client-supplied requirement, team ID, access path or PID.
    if (team.length != 10 ||
        [team rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:
              @"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"] invertedSet]].location != NSNotFound) {
        return nil;
    }
    return [NSString stringWithFormat:
        @"anchor apple generic and identifier \"%@\" and certificate leaf[subject.OU] = \"%@\""
         " and !(entitlement[\"com.apple.security.get-task-allow\"] exists)"
         " and !(entitlement[\"com.apple.security.cs.disable-library-validation\"] exists)"
         " and !(entitlement[\"com.apple.security.cs.allow-dyld-environment-variables\"] exists)",
        identifier, team];
}

inline bool matches(SecStaticCodeRef code, NSString* rule)
{
    SecRequirementRef requirement = nullptr;
    if (!code || !rule || SecRequirementCreateWithString((__bridge CFStringRef)rule,
            kSecCSDefaultFlags, &requirement) != errSecSuccess) {
        return false;
    }
    const auto result = SecStaticCodeCheckValidity(code, kSecCSCheckAllArchitectures, requirement);
    CFRelease(requirement);
    return result == errSecSuccess;
}

// Check our own identity before trusting its Team ID. Ad-hoc builds have
// no issuer and must never accept privileged requests, even in Debug builds.
inline NSString* peerRule(NSString* ownID, NSString* peerID)
{
    SecCodeRef selfCode = nullptr;
    SecStaticCodeRef own = nullptr;
    CFDictionaryRef info = nullptr;
    NSString* peer = nil;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &selfCode) == errSecSuccess &&
        SecCodeCopyStaticCode(selfCode, kSecCSDefaultFlags, &own) == errSecSuccess &&
        SecCodeCopySigningInformation(own, kSecCSSigningInformation, &info) == errSecSuccess) {
        NSString* team = [(__bridge NSDictionary*)info objectForKey:(__bridge NSString*)kSecCodeInfoTeamIdentifier];
        if (matches(own, requirement(ownID, team))) {
            peer = requirement(peerID, team);
        }
    }
    if (info) CFRelease(info);
    if (own) CFRelease(own);
    if (selfCode) CFRelease(selfCode);
    return peer;
}

inline Result decode(int32_t raw)
{
    return raw >= 0 && raw <= static_cast<int32_t>(Result::HelperPermission) ?
           static_cast<Result>(raw) : Result::HelperError;
}

} // namespace MacKeyboard::IPC
