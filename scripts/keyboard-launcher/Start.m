#import <AppKit/AppKit.h>
#import <Security/Security.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <pwd.h>
static int stopLaunch(NSString *reason) {
    [NSApplication sharedApplication];
    NSAlert *a=[NSAlert new];
    a.messageText=@"Moonlight Keyboard の起動を中止しました";
    a.informativeText=reason;
    [a runModal];
    return 1;
}
static BOOL safePath(NSString *s, BOOL directory, BOOL privateMode) {
    char full[PATH_MAX];
    const char *p=s.fileSystemRepresentation;
    struct stat st;
    return p && realpath(p,full) && !strcmp(p,full) && !lstat(p,&st) &&
       st.st_uid==getuid() && (directory ? S_ISDIR(st.st_mode) : (S_ISREG(st.st_mode) && st.st_nlink==1)) &&
       !(st.st_mode & (privateMode ? 0077 : 0022));
}
static BOOL validBundle(NSString *path) {
    SecStaticCodeRef code=NULL;
    SecRequirementRef rule=NULL;
    NSString *text=@"anchor apple generic and identifier \"com.moonlight-stream.Moonlight\" and certificate leaf[subject.OU] = \"" ML_SIGNER_TEAM "\""
       " and !(entitlement[\"com.apple.security.get-task-allow\"] exists)"
       " and !(entitlement[\"com.apple.security.cs.disable-library-validation\"] exists)"
       " and !(entitlement[\"com.apple.security.cs.allow-dyld-environment-variables\"] exists)";
    NSURL *url=[NSURL fileURLWithPath:path isDirectory:YES];
    BOOL ok=SecStaticCodeCreateWithPath((__bridge CFURLRef)url,0,&code)==errSecSuccess &&
        SecRequirementCreateWithString((__bridge CFStringRef)text,0,&rule)==errSecSuccess &&
        SecStaticCodeCheckValidity(code,kSecCSCheckAllArchitectures|kSecCSCheckNestedCode|kSecCSStrictValidate,rule)==errSecSuccess;
    if (code) CFRelease(code);
    if (rule) CFRelease(rule);
    return ok;
}
int main(void) {
    @autoreleasepool {
        if (!getuid() || geteuid() != getuid()) return 77;
        struct passwd *pw=getpwuid(getuid());
        if (!pw || !pw->pw_dir) return 1;
        NSString *home=[NSString stringWithUTF8String:pw->pw_dir];
        NSString *base=[home stringByAppendingPathComponent:@"Library/Application Support/Moonlight-Keyboard"];
        NSString *bundle=[home stringByAppendingPathComponent:@"Applications/Moonlight-Keyboard.app"];
        NSString *exe=[bundle stringByAppendingPathComponent:@"Contents/MacOS/Moonlight"];
        if (!safePath(bundle, YES, NO) || !safePath(exe, NO, NO) || !validBundle(bundle))
            return stopLaunch(@"改修版の配置または署名を確認してください。");
        NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"Contents/Info.plist"]];
        if (info[@"MLKeyboardPortable"] != (__bridge id)kCFBooleanTrue ||
            ![info[@"CFBundleExecutable"] isEqual:@"Moonlight"])
            return stopLaunch(@"専用設定モードを組み込んだ改修版が必要です。");
        if (!safePath(base, YES, YES) ||
            !safePath([base stringByAppendingPathComponent:@"portable.dat"], NO, YES) ||
            !safePath([base stringByAppendingPathComponent:@"moonlight-stream.com"], YES, YES) ||
            !safePath([base stringByAppendingPathComponent:@"moonlight-stream.com/Moonlight.ini"], NO, YES))
            return stopLaunch(@"専用設定フォルダ、portable.dat、Moonlight.ini とアクセス権を確認してください。");
        NSURL *url=[NSURL fileURLWithPath:bundle isDirectory:YES];
        NSWorkspaceOpenConfiguration *conf=[NSWorkspaceOpenConfiguration configuration];
        conf.createsNewApplicationInstance=YES;
        conf.allowsRunningApplicationSubstitution=NO;
        conf.addsToRecentItems=NO;
        conf.activates=YES;
        [[NSWorkspace sharedWorkspace] openApplicationAtURL:url configuration:conf completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!app || error || ![app.executableURL.path isEqualToString:exe])
                    exit(stopLaunch(@"改修版の起動を確認できませんでした。配置場所と専用設定を確認してください。"));
                exit(0);
            });
        }];
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
