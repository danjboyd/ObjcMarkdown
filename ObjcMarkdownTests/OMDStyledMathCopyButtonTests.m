// ObjcMarkdownTests
// SPDX-License-Identifier: GPL-2.0-or-later

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import "OMDCopyButtonsController.h"
#import "OMMarkdownRenderer.h"

@interface OMDStyledMathCopyPreview : NSObject <OMDCopyButtonsControllerDelegate>
{
    NSTextView *_textView;
    OMMarkdownRenderer *_renderer;
}
- (instancetype)initWithTextView:(NSTextView *)textView renderer:(OMMarkdownRenderer *)renderer;
@end

@implementation OMDStyledMathCopyPreview
- (instancetype)initWithTextView:(NSTextView *)textView renderer:(OMMarkdownRenderer *)renderer
{
    self = [super init];
    if (self != nil) {
        _textView = [textView retain];
        _renderer = [renderer retain];
    }
    return self;
}
- (void)dealloc
{
    [_textView release];
    [_renderer release];
    [super dealloc];
}
- (NSTextView *)previewTextView { return _textView; }
- (OMMarkdownRenderer *)previewRenderer { return _renderer; }
- (void)previewDidLayoutForCopyButtons { }
@end

@interface OMDStyledMathCopyButtonTests : XCTestCase
@end

@implementation OMDStyledMathCopyButtonTests
- (void)testStyledDisplayMathGetsAVisibleLabeledCopyButton
{
    [NSApplication sharedApplication];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:600.0];
    NSTextView *textView = [[[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 640, 600)] autorelease];
    [textView setRichText:YES];
    [[textView textContainer] setContainerSize:NSMakeSize(600, 10000)];
    [[textView textContainer] setWidthTracksTextView:NO];
    [[textView textStorage] setAttributedString:[renderer attributedStringFromMarkdown:
        @"$$\nMATH_SENTINEL_394 = 2 + 2\n$$\n"]];
    [[textView layoutManager] ensureLayoutForTextContainer:[textView textContainer]];
    [textView sizeToFit];

    OMDStyledMathCopyPreview *preview = [[[OMDStyledMathCopyPreview alloc]
        initWithTextView:textView renderer:renderer] autorelease];
    OMDCopyButtonsController *controller = [[OMDCopyButtonsController alloc] initWithDelegate:preview];
    [controller updateCodeBlockButtons];
    NSUInteger mathButtons = 0;
    for (NSView *view in [textView subviews]) {
        if ([view isKindOfClass:[NSButton class]] &&
            [[(NSButton *)view toolTip] isEqualToString:@"Copy equation source"]) {
            mathButtons++;
#if !defined(GNUSTEP)
            XCTAssertEqualObjects([(NSButton *)view accessibilityLabel], @"Copy equation source");
#endif
        }
    }
    XCTAssertEqual(mathButtons, (NSUInteger)1);
    [controller removeCopyButtons];
    [controller release];
}
@end
