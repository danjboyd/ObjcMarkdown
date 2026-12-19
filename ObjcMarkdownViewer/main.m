// ObjcMarkdownViewer
// SPDX-License-Identifier: GPL-2.0-or-later

#import "OMDAppDelegate.h"

#import "OMDViewerDefaults.h"

#if defined(_WIN32)
static NSInteger const OMDMathRenderingPolicyExternalToolsValue = 2;
#endif

static NSString *OMDApplicationName(void)
{
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *appName = [bundle objectForInfoDictionaryKey:@"ApplicationName"];
    if (![appName isKindOfClass:[NSString class]] || [appName length] == 0) {
        NSDictionary *info = [bundle infoDictionary];
        appName = [info objectForKey:@"ApplicationName"];
    }
    if (![appName isKindOfClass:[NSString class]] || [appName length] == 0) {
        return nil;
    }
    return appName;
}

static void OMDStartupTrace(NSString *message)
{
#if defined(_WIN32)
    if (message == nil || [message length] == 0) {
        return;
    }
    NSString *logPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ObjcMarkdown-startup.log"];
    NSData *existing = [NSData dataWithContentsOfFile:logPath];
    if (existing == nil) {
        [[NSData data] writeToFile:logPath atomically:YES];
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:logPath];
    if (handle != nil) {
        [handle seekToEndOfFile];
        NSString *line = [NSString stringWithFormat:@"%@\r\n", message];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (data != nil) {
            [handle writeData:data];
        }
        [handle closeFile];
    }
#else
    (void)message;
#endif
}

#if defined(GNUSTEP)
#if defined(_WIN32)
static NSString *OMDWindowsInstallRoot(void)
{
    NSString *executablePath = [[NSBundle mainBundle] executablePath];
    if (executablePath == nil || [executablePath length] == 0) {
        return nil;
    }

    return [[[executablePath stringByDeletingLastPathComponent]
        stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
}

static BOOL OMDWindowsThemeBundleExistsInDirectory(NSString *themesRoot, NSString *themeName)
{
    if (themesRoot == nil || [themesRoot length] == 0 || themeName == nil || [themeName length] == 0) {
        return NO;
    }

    NSString *bundlePath = [themesRoot stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.theme",
                                                                                                 themeName]];
    NSString *dllPath = [bundlePath stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.dll",
                                                                                               themeName]];
    return [[NSFileManager defaultManager] fileExistsAtPath:dllPath];
}

static BOOL OMDWindowsBundledExecutableExists(NSString *relativePath)
{
    NSString *bundleRoot = OMDWindowsInstallRoot();
    if (bundleRoot == nil || [bundleRoot length] == 0 ||
        relativePath == nil || [relativePath length] == 0) {
        return NO;
    }

    NSString *candidate = [bundleRoot stringByAppendingPathComponent:relativePath];
    return [[NSFileManager defaultManager] isExecutableFileAtPath:candidate];
}

static NSString *OMDWindowsPreferredThemeName(void)
{
    NSString *bundleRoot = OMDWindowsInstallRoot();
    NSMutableArray *bundledThemeRoots = [NSMutableArray array];
    NSString *userThemesRoot = [[[NSHomeDirectory() stringByAppendingPathComponent:@"GNUstep"]
        stringByAppendingPathComponent:@"Library"] stringByAppendingPathComponent:@"Themes"];
    NSString *systemThemesRoot = [[[@"C:\\clang64" stringByAppendingPathComponent:@"lib"]
        stringByAppendingPathComponent:@"GNUstep"] stringByAppendingPathComponent:@"Themes"];
    NSArray *preferredThemes = [NSArray arrayWithObjects:@"WinUITheme", @"WinUXTheme", nil];
    NSString *themeName = nil;

    if (bundleRoot != nil && [bundleRoot length] > 0) {
        [bundledThemeRoots addObject:[[[[bundleRoot stringByAppendingPathComponent:@"runtime"]
            stringByAppendingPathComponent:@"lib"] stringByAppendingPathComponent:@"GNUstep"]
            stringByAppendingPathComponent:@"Themes"]];
        [bundledThemeRoots addObject:[[[[bundleRoot stringByAppendingPathComponent:@"clang64"]
            stringByAppendingPathComponent:@"lib"] stringByAppendingPathComponent:@"GNUstep"]
            stringByAppendingPathComponent:@"Themes"]];
        for (themeName in preferredThemes) {
            for (NSString *bundledThemesRoot in bundledThemeRoots) {
                if (OMDWindowsThemeBundleExistsInDirectory(bundledThemesRoot, themeName)) {
                    return themeName;
                }
            }
        }
    }

    for (themeName in preferredThemes) {
        if (OMDWindowsThemeBundleExistsInDirectory(userThemesRoot, themeName) ||
            OMDWindowsThemeBundleExistsInDirectory(systemThemesRoot, themeName)) {
            return themeName;
        }
    }
    return nil;
}
#endif

static NSString *OMDPreferredThemeName(void)
{
#if defined(_WIN32)
    return OMDWindowsPreferredThemeName();
#else
    return @"Adwaita";
#endif
}

#if defined(_WIN32)
static BOOL OMDWindowsBundledExternalMathToolchainAvailable(void)
{
    return (OMDWindowsBundledExecutableExists(@"runtime\\texlive\\TinyTeX\\bin\\windows\\latex.exe") ||
            OMDWindowsBundledExecutableExists(@"clang64\\texlive\\TinyTeX\\bin\\windows\\latex.exe")) &&
           (OMDWindowsBundledExecutableExists(@"runtime\\texlive\\TinyTeX\\bin\\windows\\dvipng.exe") ||
            OMDWindowsBundledExecutableExists(@"clang64\\texlive\\TinyTeX\\bin\\windows\\dvipng.exe"));
}

static void OMDEnsureWindowsDefaultPreferences(void)
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id value = [defaults objectForKey:OMDMathRenderingPolicyDefaultsKey];
    if ((value == nil || ![value respondsToSelector:@selector(integerValue)]) &&
        OMDWindowsBundledExternalMathToolchainAvailable()) {
        [defaults setInteger:OMDMathRenderingPolicyExternalToolsValue
                      forKey:OMDMathRenderingPolicyDefaultsKey];
        [defaults synchronize];
    }

    value = [defaults objectForKey:@"NSMenuLocations"];
    if (value != nil) {
        [defaults removeObjectForKey:@"NSMenuLocations"];
        [defaults synchronize];
        OMDStartupTrace(@"main: cleared stale NSMenuLocations");
    }
}
#endif

// GNUstep's theme, menu style, decoration, offset checks and app icon,
// registered rather than written: the global domain is every GNUstep
// app's, so writing there changed other apps too (#335). A theme chosen in
// Preferences (which writes the global GSTheme, like GNUstep's own
// preferences) or anywhere else still wins over these.
static void OMDEnsureDefaultPreferences(void)
{
    OMDRegisterGNUstepFallbackDefaults([NSUserDefaults standardUserDefaults],
                                       OMDPreferredThemeName());
#if defined(_WIN32)
    OMDEnsureWindowsDefaultPreferences();
#endif
}
#endif

static void OMDUncaughtExceptionHandler(NSException *exception)
{
    if (exception == nil) {
        OMDStartupTrace(@"uncaught exception: <nil>");
        return;
    }

    OMDStartupTrace([NSString stringWithFormat:@"uncaught exception name: %@",
                                               [exception name]]);
    OMDStartupTrace([NSString stringWithFormat:@"uncaught exception reason: %@",
                                               [exception reason]]);
    NSArray *symbols = [exception callStackSymbols];
    if (symbols != nil && [symbols count] > 0) {
        OMDStartupTrace(@"uncaught exception stack:");
        for (NSString *symbol in symbols) {
            OMDStartupTrace(symbol);
        }
    }
}

int main(int argc, char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    OMDStartupTrace(@"main: pool created");
    NSSetUncaughtExceptionHandler(&OMDUncaughtExceptionHandler);
    OMDStartupTrace(@"main: exception handler set");
    NSString *applicationName = OMDApplicationName();
    if (applicationName != nil && [applicationName length] > 0) {
        [[NSProcessInfo processInfo] setProcessName:applicationName];
    }
#if defined(GNUSTEP)
    OMDEnsureDefaultPreferences();
    OMDStartupTrace(@"main: default preferences ensured");
#endif
    NSApplication *app = nil;
    @try {
        app = [NSApplication sharedApplication];
        OMDStartupTrace(@"main: sharedApplication ok");
    } @catch (id exception) {
        OMDStartupTrace([NSString stringWithFormat:@"main: sharedApplication threw class=%@ description=%@",
                                                   NSStringFromClass([exception class]),
                                                   exception]);
        NSLog(@"MarkdownViewer: sharedApplication failed: %@", exception);
        [pool drain];
        return 1;
    }
    OMDAppDelegate *delegate = [[OMDAppDelegate alloc] init];
    OMDStartupTrace(@"main: delegate created");
    [app setDelegate:delegate];
    OMDStartupTrace(@"main: delegate set");
    @try {
        [app run];
        OMDStartupTrace(@"main: app run returned");
    } @catch (id exception) {
        OMDStartupTrace([NSString stringWithFormat:@"main: app run threw class=%@ description=%@",
                                                   NSStringFromClass([exception class]),
                                                   exception]);
        NSLog(@"MarkdownViewer: app run failed: %@", exception);
        [delegate release];
        [pool drain];
        return 1;
    }
    [delegate release];
    [pool drain];
    return 0;
}
