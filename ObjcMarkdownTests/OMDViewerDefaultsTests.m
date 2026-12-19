// ObjcMarkdownTests
// SPDX-License-Identifier: GPL-2.0-or-later

#import <XCTest/XCTest.h>

#import "OMDViewerDefaults.h"

@interface OMDViewerDefaultsTests : XCTestCase
@end

@implementation OMDViewerDefaultsTests

// The GNUstep defaults the app wants by default (#335).
- (void)testGNUstepFallbackDefaultsHoldTheAppsChoices
{
    NSDictionary *values = OMDGNUstepFallbackDefaults(@"Adwaita");
    XCTAssertEqualObjects([values objectForKey:@"GSTheme"], @"Adwaita");
    XCTAssertEqualObjects([values objectForKey:@"NSMenuInterfaceStyle"], @"NSWindows95InterfaceStyle");
    XCTAssertEqualObjects([values objectForKey:@"GSWindowDecoration"], @"Default");
    XCTAssertTrue([[values objectForKey:@"GSBackChecksOffsetsWithoutNetRequests"] boolValue]);
    XCTAssertTrue([[values objectForKey:@"GSBackChecksOffsetsOnScreen"] boolValue]);
    XCTAssertTrue([[values objectForKey:@"GSSuppressAppIcon"] boolValue]);
    XCTAssertEqual([values count], (NSUInteger)6);
}

// Without a preferred theme (Windows with no bundled theme) the theme is
// left to GNUstep.
- (void)testGNUstepFallbackDefaultsLeaveTheThemeWithoutAPreference
{
    XCTAssertNil([OMDGNUstepFallbackDefaults(nil) objectForKey:@"GSTheme"]);
    XCTAssertNil([OMDGNUstepFallbackDefaults(@"") objectForKey:@"GSTheme"]);
}

// Registering writes nothing to the global domain, which every GNUstep app
// reads (#335), and the values are then visible to GNUstep's lookups.
- (void)testRegisteringWritesNothingToTheGlobalDomain
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *before = [[[defaults persistentDomainForName:NSGlobalDomain] copy] autorelease];

    OMDRegisterGNUstepFallbackDefaults(defaults, @"Adwaita");

    NSDictionary *after = [defaults persistentDomainForName:NSGlobalDomain];
    XCTAssertEqualObjects(after, before);
    NSDictionary *registered = [defaults volatileDomainForName:NSRegistrationDomain];
    XCTAssertEqualObjects([registered objectForKey:@"GSSuppressAppIcon"], [NSNumber numberWithBool:YES]);
    XCTAssertEqualObjects([registered objectForKey:@"NSMenuInterfaceStyle"], @"NSWindows95InterfaceStyle");
}

@end
