// ObjcMarkdownTests
// SPDX-License-Identifier: GPL-2.0-or-later

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import <dispatch/dispatch.h>
#import "OMMarkdownRenderer.h"
#import "OMRenderedObject.h"
#import "OMTextTable.h"
#import "OMTheme.h"
#import "OMAppKitSerialization.h"
#import "OMMermaidERDrawing.h"
#import "OMMermaidERLayout.h"
#import "OMTestPaths.h"

// OMMarkdownRendererTables.m: turns the #346 skip off and on.
OM_EXPORT void OMPipeTableSetSkipsUnusedRowHeightsForTesting(BOOL skips);
OM_EXPORT void OMTextTableSetCachesCellWidthsForTesting(BOOL caches);

static NSArray *OMDTestExecutableCandidateNames(NSString *name)
{
    if (name == nil || [name length] == 0) {
        return [NSArray array];
    }

    NSMutableArray *candidates = [NSMutableArray arrayWithObject:name];
#if defined(_WIN32)
    NSString *lowercase = [name lowercaseString];
    if (![lowercase hasSuffix:@".exe"] &&
        ![lowercase hasSuffix:@".cmd"] &&
        ![lowercase hasSuffix:@".bat"] &&
        ![lowercase hasSuffix:@".com"]) {
        [candidates addObject:[name stringByAppendingString:@".exe"]];
        [candidates addObject:[name stringByAppendingString:@".cmd"]];
        [candidates addObject:[name stringByAppendingString:@".bat"]];
        [candidates addObject:[name stringByAppendingString:@".com"]];
    }
#endif
    return candidates;
}

static NSString *OMDTestExecutablePathInDirectory(NSString *directory,
                                                  NSString *name,
                                                  NSFileManager *fileManager)
{
    if (directory == nil || [directory length] == 0 || name == nil || [name length] == 0) {
        return nil;
    }

    for (NSString *candidateName in OMDTestExecutableCandidateNames(name)) {
        NSString *candidate = [directory stringByAppendingPathComponent:candidateName];
        if ([fileManager isExecutableFileAtPath:candidate]) {
            return candidate;
        }
    }
    return nil;
}

static NSString *OMDTestExecutablePathNamed(NSString *name)
{
    if (name == nil || [name length] == 0) {
        return nil;
    }

    NSFileManager *fileManager = [NSFileManager defaultManager];
    if ([name rangeOfString:@"/"].location != NSNotFound ||
        [name rangeOfString:@"\\"].location != NSNotFound) {
        for (NSString *candidateName in OMDTestExecutableCandidateNames(name)) {
            if ([fileManager isExecutableFileAtPath:candidateName]) {
                return candidateName;
            }
        }
    }

    NSDictionary *environment = [[NSProcessInfo processInfo] environment];
    NSString *pathValue = [environment objectForKey:@"PATH"];
    if (pathValue != nil && [pathValue length] > 0) {
#if defined(_WIN32)
        NSString *separator = ([pathValue rangeOfString:@";"].location != NSNotFound) ? @";" : @":";
#else
        NSString *separator = @":";
#endif
        NSArray *searchPaths = [pathValue componentsSeparatedByString:separator];
        for (NSString *searchPath in searchPaths) {
            NSString *resolved = OMDTestExecutablePathInDirectory(searchPath, name, fileManager);
            if (resolved != nil) {
                return resolved;
            }
        }
    }

    NSString *fallback = OMDTestExecutablePathInDirectory(@"/usr/bin", name, fileManager);
    if (fallback != nil) {
        return fallback;
    }
    return nil;
}

static BOOL OMDMathToolchainAvailable(void)
{
    return OMDTestExecutablePathNamed(@"dvisvgm") != nil &&
           (OMDTestExecutablePathNamed(@"latex") != nil ||
            OMDTestExecutablePathNamed(@"tex") != nil);
}

@interface OMMarkdownRendererTests : XCTestCase
@end

@implementation OMMarkdownRendererTests

- (void)setUp
{
    [super setUp];
    [NSApplication sharedApplication];
}

- (NSString *)temporaryImagePathWithExtension:(NSString *)extension
{
    NSString *directory = NSTemporaryDirectory();
    if (directory == nil || [directory length] == 0) {
        directory = @"/tmp";
    }
    NSString *fileName = [NSString stringWithFormat:@"objcmarkdown-image-%@.%@",
                          [[NSProcessInfo processInfo] globallyUniqueString],
                          extension];
    return [directory stringByAppendingPathComponent:fileName];
}

- (NSString *)writeTemporaryImageWithSize:(NSSize)size
{
    NSString *path = [self temporaryImagePathWithExtension:@"png"];
    NSImage *image = [[[NSImage alloc] initWithSize:size] autorelease];
    [image lockFocus];
    [[NSColor colorWithCalibratedRed:0.15 green:0.45 blue:0.85 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0.0, 0.0, size.width, size.height));
    [image unlockFocus];

    NSData *tiff = [image TIFFRepresentation];
    NSBitmapImageRep *bitmap = tiff != nil ? [NSBitmapImageRep imageRepWithData:tiff] : nil;
    NSData *png = bitmap != nil ? [bitmap representationUsingType:NSPNGFileType
                                                       properties:[NSDictionary dictionary]] : nil;
    NSData *data = png != nil ? png : tiff;
    if (data != nil) {
        [data writeToFile:path atomically:YES];
    }
    return path;
}

- (NSString *)writeTemporaryImage
{
    return [self writeTemporaryImageWithSize:NSMakeSize(8.0, 8.0)];
}

- (void)removeFileIfPresent:(NSString *)path
{
    if (path == nil) {
        return;
    }
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
}

- (NSString *)uniqueRemoteImageURLString
{
    return [NSString stringWithFormat:@"https://example.invalid/%@.png",
            [[NSProcessInfo processInfo] globallyUniqueString]];
}

- (NSURL *)linkURLInRenderedString:(NSAttributedString *)rendered
                    forVisibleText:(NSString *)visibleText
{
    if (rendered == nil || visibleText == nil || [visibleText length] == 0) {
        return nil;
    }

    NSString *text = [rendered string];
    NSRange range = [text rangeOfString:visibleText];
    if (range.location == NSNotFound) {
        return nil;
    }
    NSDictionary *attrs = [rendered attributesAtIndex:range.location effectiveRange:NULL];
    id linkValue = [attrs objectForKey:NSLinkAttributeName];
    if ([linkValue isKindOfClass:[NSURL class]]) {
        return (NSURL *)linkValue;
    }
    return nil;
}

- (NSUInteger)attachmentCharacterCountInRenderedString:(NSAttributedString *)rendered
{
    if (rendered == nil) {
        return 0;
    }
    NSString *text = [rendered string];
    NSUInteger length = [text length];
    NSUInteger count = 0;
    NSUInteger index = 0;
    for (; index < length; index++) {
        if ([text characterAtIndex:index] == NSAttachmentCharacter) {
            count += 1;
        }
    }
    return count;
}

- (NSTextAttachment *)firstAttachmentInRenderedString:(NSAttributedString *)rendered
{
    if (rendered == nil || [rendered length] == 0) {
        return nil;
    }

    NSString *text = [rendered string];
    NSUInteger index = 0;
    for (; index < [text length]; index++) {
        if ([text characterAtIndex:index] != NSAttachmentCharacter) {
            continue;
        }
        NSDictionary *attrs = [rendered attributesAtIndex:index effectiveRange:NULL];
        NSTextAttachment *attachment = [attrs objectForKey:NSAttachmentAttributeName];
        if ([attachment isKindOfClass:[NSTextAttachment class]]) {
            return attachment;
        }
    }
    return nil;
}

- (void)testBasicMarkdownRenders
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"# Title\n\nSome *italic* and **bold** text.";

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);
    XCTAssertTrue([rendered length] > 0);
}

- (void)testBaseThemeAttributesApplied
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"Plain text";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);
    XCTAssertTrue([rendered length] > 0);

    NSDictionary *attrs = [rendered attributesAtIndex:0 effectiveRange:NULL];
    NSFont *font = [attrs objectForKey:NSFontAttributeName];
    NSColor *color = [attrs objectForKey:NSForegroundColorAttributeName];

    XCTAssertNotNil(font);
    XCTAssertNotNil(color);
}

- (void)testStrikethroughAppliesInlineStyle
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Keep ~~remove~~ text."];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange range = [text rangeOfString:@"remove"];
    XCTAssertTrue(range.location != NSNotFound);
    if (range.location == NSNotFound) {
        return;
    }

    NSDictionary *attrs = [rendered attributesAtIndex:range.location effectiveRange:NULL];
    NSNumber *style = [attrs objectForKey:NSStrikethroughStyleAttributeName];
    XCTAssertNotNil(style);
    XCTAssertEqual([style integerValue], (NSInteger)NSUnderlineStyleSingle);
}

- (BOOL)isStruckText:(NSString *)needle inRenderedString:(NSAttributedString *)rendered
{
    NSRange range = [[rendered string] rangeOfString:needle];
    if (range.location == NSNotFound) {
        return NO;
    }
    NSNumber *style = [rendered attribute:NSStrikethroughStyleAttributeName atIndex:range.location effectiveRange:NULL];
    return style != nil && [style integerValue] != 0;
}

- (void)testStrikethroughLeavesTildeFencedCodeIntact
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"~~~python\nx = 1 ~~y~~\n~~~\n\nAfter ~~gone~~ text."];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"x = 1 ~~y~~"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"<del>"].location == NSNotFound);
    XCTAssertFalse([self isStruckText:@"x = 1" inRenderedString:rendered]);
    XCTAssertTrue([self isStruckText:@"gone" inRenderedString:rendered]);
}

- (void)testStrikethroughLeavesIndentedCodeIntact
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Para\n\n    code ~~x~~\n"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"code ~~x~~"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"<del>"].location == NSNotFound);
}

- (void)testStrikethroughDoesNotPairAcrossParagraphs
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"a ~~b\n\nc~~ d"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"a ~~b"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"c~~ d"].location != NSNotFound);
    XCTAssertFalse([self isStruckText:@"b" inRenderedString:rendered]);
}

- (void)testStrikethroughFollowsFlankingRules
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"a ~~ b ~~z~~ end"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"a ~~ b z end"].location != NSNotFound);
    XCTAssertFalse([self isStruckText:@" b " inRenderedString:rendered]);
    XCTAssertTrue([self isStruckText:@"z" inRenderedString:rendered]);
}

- (void)testStrikethroughAppliesWhenInlineHTMLIsIgnored
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setInlineHTMLPolicy:OMMarkdownHTMLPolicyIgnore];
    [options setBlockHTMLPolicy:OMMarkdownHTMLPolicyIgnore];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Keep ~~remove~~ text."];
    XCTAssertTrue([[rendered string] rangeOfString:@"Keep remove text."].location != NSNotFound);
    XCTAssertTrue([self isStruckText:@"remove" inRenderedString:rendered]);
}

- (void)testStrikeTagOnItsOwnLineDoesNotStrikeFollowingText
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"<del>\n\nAfter text."];
    XCTAssertFalse([self isStruckText:@"After" inRenderedString:rendered]);
}

- (void)testFrontMatterIsHiddenAndKeepsSourceLines
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"---\ntitle: Sample\ntags: [a]\n---\n\n# Heading\n"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"title:"].location == NSNotFound);
    XCTAssertTrue([text hasPrefix:@"Heading"]);
    NSDictionary *anchor = [[renderer blockAnchors] firstObject];
    XCTAssertNotNil(anchor);
    XCTAssertEqual([[anchor objectForKey:OMMarkdownRendererAnchorSourceStartLineKey] integerValue], (NSInteger)6);
}

- (void)testLeadingThematicBreakIsNotFrontMatter
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"---\nIntro text\n---\n"];
    XCTAssertTrue([[rendered string] rangeOfString:@"Intro text"].location != NSNotFound);
}

- (void)testNoParagraphSpacingInCodeBlocksAndLists
{
    // AppKit and libs-gui after 0.32 honour paragraph spacing; blank lines
    // already space the blocks, so none is set, or code lines and list
    // items spread (#245, #321).
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"1. one\n2. two\n\n```c\nint a;\nint b;\n```\n\nafter\n"];
    NSUInteger length = [rendered length];
    NSUInteger index = 0;
    while (index < length) {
        NSRange effective;
        NSParagraphStyle *style = [rendered attribute:NSParagraphStyleAttributeName
                                              atIndex:index
                                       effectiveRange:&effective];
        XCTAssertEqualWithAccuracy([style paragraphSpacing], 0.0, 0.01);
        index = NSMaxRange(effective);
    }
}

- (void)testHardBreakDoesNotAddParagraphSpacing
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"line one  \nline two\n\nnext"];
    NSString *text = [rendered string];
    NSRange first = [text rangeOfString:@"line one"];
    NSRange second = [text rangeOfString:@"line two"];
    XCTAssertTrue(first.location != NSNotFound && second.location != NSNotFound);
    if (first.location == NSNotFound || second.location == NSNotFound) {
        return;
    }
    NSParagraphStyle *firstStyle = [rendered attribute:NSParagraphStyleAttributeName atIndex:first.location effectiveRange:NULL];
    NSParagraphStyle *secondStyle = [rendered attribute:NSParagraphStyleAttributeName atIndex:second.location effectiveRange:NULL];
    XCTAssertEqualWithAccuracy([firstStyle paragraphSpacing], 0.0, 0.01);
    // No paragraph spacing on any platform: blank lines space the blocks (#245, #321).
    XCTAssertEqualWithAccuracy([secondStyle paragraphSpacing], 0.0, 0.01);
    XCTAssertNil([rendered attribute:@"OMHardLineBreak" atIndex:NSMaxRange(first) effectiveRange:NULL]);
}

- (void)testLooseListEndsWithOneBlankLine
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *text = [[renderer attributedStringFromMarkdown:@"- a\n\n- b\n\nAfter"] string];
    XCTAssertTrue([text rangeOfString:@"b\n\nAfter"].location != NSNotFound);
}

- (void)testItalicAppliesFontOrObliquenessStyle
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Some *italic* text."];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange range = [text rangeOfString:@"italic"];
    XCTAssertTrue(range.location != NSNotFound);
    if (range.location == NSNotFound) {
        return;
    }

    NSDictionary *attrs = [rendered attributesAtIndex:range.location effectiveRange:NULL];
    NSNumber *obliqueness = [attrs objectForKey:NSObliquenessAttributeName];
    NSFont *font = [attrs objectForKey:NSFontAttributeName];
    BOOL hasVisibleItalicStyle = (obliqueness != nil && [obliqueness doubleValue] != 0.0);
    if (!hasVisibleItalicStyle && font != nil) {
        NSFontManager *manager = [NSFontManager sharedFontManager];
        hasVisibleItalicStyle = (([manager traitsOfFont:font] & NSItalicFontMask) != 0);
    }
    XCTAssertTrue(hasVisibleItalicStyle);
}

- (OMTextTable *)textTableInRenderedString:(NSAttributedString *)rendered range:(NSRange *)rangeOut
{
    NSUInteger index = 0;
    while (index < [rendered length]) {
        NSRange effective;
        OMTextTable *table = [rendered attribute:OMTextTableAttributeName
                                         atIndex:index
                           longestEffectiveRange:&effective
                                         inRange:NSMakeRange(0, [rendered length])];
        if (table != nil) {
            if (rangeOut != NULL) {
                *rangeOut = effective;
            }
            return table;
        }
        index = NSMaxRange(effective);
    }
    return nil;
}

// The x where the tab before text (or the line, for a first cell) puts it.
- (CGFloat)cellXForText:(NSString *)text inRenderedString:(NSAttributedString *)rendered
{
    NSString *string = [rendered string];
    NSRange found = [string rangeOfString:text];
    if (found.location == NSNotFound) {
        return -1.0;
    }
    NSParagraphStyle *style = [rendered attribute:NSParagraphStyleAttributeName atIndex:found.location effectiveRange:NULL];
    NSRange line = [string lineRangeForRange:found];
    NSUInteger start = found.location;
    while (start < NSMaxRange(found) && [string characterAtIndex:start] == '\t') {
        start += 1;
    }
    NSUInteger tabs = 0;
    NSUInteger index = line.location;
    for (; index < start; index++) {
        if ([string characterAtIndex:index] == '\t') {
            tabs += 1;
        }
    }
    if (tabs == 0) {
        return [style firstLineHeadIndent];
    }
    return [(NSTextTab *)[[style tabStops] objectAtIndex:tabs - 1] location];
}

- (void)testPipeTableRendersAsSelectableText
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"| Name | Value |\n| ---- | ----: |\n| alpha | 1 |\n| beta | 23 |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertFalse([rendered containsAttachments]);
    XCTAssertTrue([[rendered string] hasPrefix:@"Name\tValue\nalpha\t1\nbeta\t23"], @"%@", [rendered string]);
    NSRange range;
    OMTextTable *table = [self textTableInRenderedString:rendered range:&range];
    XCTAssertNotNil(table);
    XCTAssertEqual([table rowCount], (NSUInteger)3);
    XCTAssertEqual([[table columnEdges] count], (NSUInteger)3);
    XCTAssertEqualObjects([table markdown], markdown);
    NSUInteger beta = [[rendered string] rangeOfString:@"beta"].location;
    XCTAssertEqualObjects([rendered attribute:OMTextTableRowAttributeName atIndex:beta effectiveRange:NULL], @2);
}

- (void)testPipeTableAcceptsSingleDashSeparators
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"| a | b |\n|:-|-:|\n| 1 | 2 |"];
    XCTAssertNotNil([self textTableInRenderedString:rendered range:NULL]);
}

- (void)testPipeTableAlignsCellsWithinTheirColumns
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:1200.0];
    NSString *markdown = @"| Name | Middle | Value |\n| ---- | :----: | ----: |\n| alpha | x | 1 |\n| beta | wide text | 23456 |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    OMTextTable *table = [self textTableInRenderedString:rendered range:NULL];
    XCTAssertNotNil(table);
    NSArray *edges = [table columnEdges];
    // Left: both at the column's start. Right: the narrower value starts further right.
    XCTAssertEqualWithAccuracy([self cellXForText:@"alpha" inRenderedString:rendered],
                               [self cellXForText:@"beta" inRenderedString:rendered], 0.5);
    XCTAssertTrue([self cellXForText:@"alpha" inRenderedString:rendered] > [[edges objectAtIndex:0] doubleValue]);
    CGFloat one = [self cellXForText:@"\t1\n" inRenderedString:rendered];
    CGFloat many = [self cellXForText:@"\t23456" inRenderedString:rendered];
    XCTAssertTrue(one > many);
    XCTAssertTrue(one < [[edges objectAtIndex:3] doubleValue]);
    // Centre: the short cell sits inside the wide one's span.
    CGFloat x = [self cellXForText:@"\tx\t" inRenderedString:rendered];
    CGFloat wide = [self cellXForText:@"\twide text" inRenderedString:rendered];
    XCTAssertTrue(x > wide);
    XCTAssertTrue(x > [[edges objectAtIndex:1] doubleValue] && x < [[edges objectAtIndex:2] doubleValue]);
}

- (void)testPipeTableHeaderIsBoldAndCellsReadable
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:1200.0];
    NSString *markdown = @"Paragraph.\n\n| Name | Value |\n| ---- | ----: |\n| alpha | 1 |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    NSFont *paragraphFont = [rendered attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    NSFont *headerFont = [rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"Name"].location effectiveRange:NULL];
    NSFont *cellFont = [rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"alpha"].location effectiveRange:NULL];
    XCTAssertTrue(([[NSFontManager sharedFontManager] traitsOfFont:headerFont] & NSBoldFontMask) != 0);
    XCTAssertEqualWithAccuracy([cellFont pointSize], [paragraphFont pointSize], 0.5);
}

- (void)testPipeTableWrapsCellsToNarrowPreviewWidth
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:300.0];
    NSString *markdown = @"| Area | Notes |\n| --- | --- |\n| Parsing | Handles standard pipe table delimiter row and alignment markers. |\n| Rendering | Output should stay column-aligned and legible on dark theme. |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    OMTextTable *table = [self textTableInRenderedString:rendered range:NULL];
    XCTAssertNotNil(table);
    XCTAssertTrue([[[table columnEdges] lastObject] doubleValue] <= 300.0);
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"Row 1"].location == NSNotFound);
    // The long note spans several lines, all in row 1.
    NSRange row;
    [rendered attribute:OMTextTableRowAttributeName atIndex:[text rangeOfString:@"Parsing"].location
  longestEffectiveRange:&row inRange:NSMakeRange(0, [rendered length])];
    NSString *rowText = [text substringWithRange:row];
    XCTAssertTrue([[rowText componentsSeparatedByString:@"\n"] count] > 2, @"%@", rowText);
    XCTAssertTrue([rowText rangeOfString:@"Handles"].location != NSNotFound);
    XCTAssertTrue([rowText rangeOfString:@"markers."].location != NSNotFound);
}

- (void)testPipeTableBreaksAWordWiderThanItsColumn
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:240.0];
    NSString *markdown = @"| a | b |\n|---|---|\n| x | Supercalifragilisticexpialidocious-and-then-some-more |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil([self textTableInRenderedString:rendered range:NULL]);
    NSString *joined = [[[rendered string] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                        componentsJoinedByString:@""];
    XCTAssertTrue([joined rangeOfString:@"Supercalifragilisticexpialidocious-and-then-some-more"].location != NSNotFound);
}

// Every attribute run of a rendered string, with values printed by content
// (fonts by name and size, table grids by their edges, attachments by size)
// and without pointers, so two renders can be compared exactly.
- (NSString *)attributeDumpOf346:(NSAttributedString *)rendered
{
    NSMutableString *dump = [NSMutableString stringWithString:[rendered string]];
    NSRegularExpression *pointer = [NSRegularExpression regularExpressionWithPattern:@"0x[0-9a-fA-F]+" options:0 error:NULL];
    NSUInteger index = 0;
    while (index < [rendered length]) {
        NSRange run;
        NSDictionary *attributes = [rendered attributesAtIndex:index effectiveRange:&run];
        [dump appendFormat:@"\n%@", NSStringFromRange(run)];
        for (NSString *key in [[attributes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            id value = [attributes objectForKey:key];
            NSString *text = nil;
            if ([value isKindOfClass:[NSFont class]]) {
                text = [NSString stringWithFormat:@"%@ %.3f", [value fontName], [value pointSize]];
            } else if ([value isKindOfClass:[OMTextTable class]]) {
                OMTextTable *table = value;
                text = [NSString stringWithFormat:@"table edges=%@ rows=%lu border=%.3f",
                        [[table columnEdges] componentsJoinedByString:@","],
                        (unsigned long)[table rowCount], [table borderWidth]];
            } else if ([value isKindOfClass:[NSTextAttachment class]]) {
                id<NSTextAttachmentCell> cell = [(NSTextAttachment *)value attachmentCell];
                text = [NSString stringWithFormat:@"attachment %@ %@", NSStringFromClass([(id)cell class]),
                        NSStringFromSize([cell cellSize])];
            } else {
                text = [value description];
            }
            text = [pointer stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, [text length]) withTemplate:@"0x"];
            [dump appendFormat:@" | %@=%@", key, text];
        }
        index = NSMaxRange(run);
    }
    return dump;
}

// Tables in many shapes: alignment, inline markup, links, an escaped pipe,
// empty cells, an unbreakable word, many columns, header only, in a list
// and a quote, and repeated small ones.
- (NSString *)tableHeavyMarkdown346
{
    NSMutableString *markdown = [NSMutableString string];
    [markdown appendString:@"| Area | Notes | Count |\n| :--- | :---: | ---: |\n"
                           "| Parsing | Handles standard pipe table delimiter rows, **bold**, _emphasis_ and `inline code`. | 1 |\n"
                           "| Rendering | Output should stay column-aligned and legible, with a [link](https://example.org) and an escaped \\| pipe. | 22 |\n"
                           "| | empty first cell | 333 |\n"
                           "| Long | Supercalifragilisticexpialidocious-and-then-some-more-without-any-break | 4 |\n\n"];
    [markdown appendString:@"| a | b | c | d | e | f | g | h |\n|---|---|---|---|---|---|---|---|\n"
                           "| one | two | three | four | five | six | seven | eight |\n"
                           "| a longer cell that wraps | b | c | d | e | f | g | h |\n\n"];
    [markdown appendString:@"| Only | Header |\n| --- | --- |\n\n"];
    [markdown appendString:@"- In a list:\n\n  | x | y |\n  |---|---|\n  | 1 | 2 |\n\n"];
    [markdown appendString:@"> In a quote:\n>\n> | x | y |\n> |---|---|\n> | quoted cell with more words in it | 2 |\n\n"];
    NSUInteger section = 1;
    for (; section <= 5; section++) {
        [markdown appendFormat:@"## Section %lu\n\nA paragraph with **important text**, _emphasis_, inline `code`.\n\n"
                                "| Item | Value |\n|---|---|\n| Alpha | 123 |\n| Beta | 456 |\n\n", (unsigned long)section];
    }
    return markdown;
}

// Text tables don't lay out their cells for row heights nobody reads
// (#346). The skip must not change a single attribute of the output.
- (void)testTextTablesRenderTheSameWithoutUnusedRowHeights
{
    NSString *markdown = [self tableHeavyMarkdown346];

    CGFloat widths[] = { 680.0, 300.0, 140.0, 0.0 };
    CGFloat zooms[] = { 1.0, 1.5 };
    NSUInteger tables = 0;
    NSUInteger w = 0;
    for (; w < sizeof(widths) / sizeof(widths[0]); w++) {
        NSUInteger z = 0;
        for (; z < sizeof(zooms) / sizeof(zooms[0]); z++) {
            NSUInteger overflow = 0;
            for (; overflow < 2; overflow++) {
                OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
                [renderer setLayoutWidth:widths[w]];
                [renderer setZoomScale:zooms[z]];
                [renderer setAllowTableHorizontalOverflow:(overflow == 1)];

                OMPipeTableSetSkipsUnusedRowHeightsForTesting(NO);
                NSString *measured = [self attributeDumpOf346:[renderer attributedStringFromMarkdown:markdown]];
                OMPipeTableSetSkipsUnusedRowHeightsForTesting(YES);
                NSString *skipped = [self attributeDumpOf346:[renderer attributedStringFromMarkdown:markdown]];

                XCTAssertEqualObjects(skipped, measured, @"width %.0f zoom %.1f overflow %lu",
                                      widths[w], zooms[z], (unsigned long)overflow);
                if ([skipped rangeOfString:@"table edges="].location != NSNotFound) {
                    tables += 1;
                }
            }
        }
    }
    XCTAssertTrue(tables > 0, @"no text table was rendered");
}

// Each cell is measured once per table (#346). The cache must not change a
// single attribute of the output.
- (void)testTextTablesRenderTheSameWithCellWidthsMeasuredOnce
{
    NSString *markdown = [self tableHeavyMarkdown346];
    CGFloat widths[] = { 680.0, 300.0, 140.0, 0.0 };
    CGFloat zooms[] = { 1.0, 1.5 };
    NSUInteger tables = 0;
    NSUInteger w = 0;
    for (; w < sizeof(widths) / sizeof(widths[0]); w++) {
        NSUInteger z = 0;
        for (; z < sizeof(zooms) / sizeof(zooms[0]); z++) {
            NSUInteger overflow = 0;
            for (; overflow < 2; overflow++) {
                OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
                [renderer setLayoutWidth:widths[w]];
                [renderer setZoomScale:zooms[z]];
                [renderer setAllowTableHorizontalOverflow:(overflow == 1)];

                OMTextTableSetCachesCellWidthsForTesting(NO);
                NSString *measuredEachTime = [self attributeDumpOf346:[renderer attributedStringFromMarkdown:markdown]];
                OMTextTableSetCachesCellWidthsForTesting(YES);
                NSString *measuredOnce = [self attributeDumpOf346:[renderer attributedStringFromMarkdown:markdown]];

                XCTAssertEqualObjects(measuredOnce, measuredEachTime, @"width %.0f zoom %.1f overflow %lu",
                                      widths[w], zooms[z], (unsigned long)overflow);
                if ([measuredOnce rangeOfString:@"table edges="].location != NSNotFound) {
                    tables += 1;
                }
            }
        }
    }
    XCTAssertTrue(tables > 0, @"no text table was rendered");
}

- (void)testWrappedTextTableFillsTheLineLikeAHeadingRule
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:400.0];
    NSString *markdown = @"| Name | Description |\n|---|---|\n"
                         @"| Alpha | A long description that has to wrap inside its column to fit the table in the line |";
    OMTextTable *table = [self textTableInRenderedString:[renderer attributedStringFromMarkdown:markdown] range:NULL];
    XCTAssertNotNil(table);
    CGFloat right = [[[table columnEdges] lastObject] doubleValue] + [table borderWidth];
    XCTAssertTrue(right <= 400.0, @"the table must fit the line");
    XCTAssertTrue(right >= 398.0, @"a wrapped table runs to the end of the line, as a heading rule does");
}

- (void)testHeadingsInMarkdownMatchTheRenderedHeadings
{
    NSString *markdown = @"---\ntitle: x\n---\n\n# Intro\n\nText.\n\nSetext *two*\n------------\n\n"
                         @"> ## Quoted\n\n# Intro\n\n```\n# not a heading\n```\n\n### Last `code`\n";
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer attributedStringFromMarkdown:markdown];
    NSArray *rendered = [renderer headings];
    NSArray *parsed = [OMMarkdownRenderer headingsInMarkdown:markdown];
    XCTAssertEqual([parsed count], (NSUInteger)5);
    XCTAssertEqual([parsed count], [rendered count]);
    NSArray *keys = [NSArray arrayWithObjects:OMMarkdownRendererHeadingLevelKey, OMMarkdownRendererHeadingTitleKey,
                                              OMMarkdownRendererHeadingAnchorKey, OMMarkdownRendererHeadingSourceLineKey, nil];
    NSUInteger index = 0;
    for (; index < MIN([parsed count], [rendered count]); index++) {
        for (NSString *key in keys) {
            XCTAssertEqualObjects([[parsed objectAtIndex:index] objectForKey:key],
                                  [[rendered objectAtIndex:index] objectForKey:key]);
        }
        NSRange range = [[[parsed objectAtIndex:index] objectForKey:OMMarkdownRendererHeadingRangeKey] rangeValue];
        XCTAssertEqual(range.location, (NSUInteger)NSNotFound);
    }
    XCTAssertEqualObjects([[parsed objectAtIndex:3] objectForKey:OMMarkdownRendererHeadingAnchorKey], @"intro-1");
}

- (void)testDrawnFlowchartSaysClickActionsArentFollowed
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *withClick = @"```mermaid\nflowchart TD\n  A --> B\n  click A \"https://example.com\"\n```\n";
    NSString *withoutClick = @"```mermaid\nflowchart TD\n  A --> B\n```\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:withClick];
    XCTAssertNotNil([self firstAttachmentInRenderedString:rendered]);
    XCTAssertTrue([[rendered string] rangeOfString:@"click actions aren't followed"].location != NSNotFound);
    rendered = [renderer attributedStringFromMarkdown:withoutClick];
    XCTAssertTrue([[rendered string] rangeOfString:@"click"].location == NSNotFound);
}

- (void)testPipeTableAllowsHorizontalOverflowInsteadOfStackedFallback
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:220.0];
    [renderer setAllowTableHorizontalOverflow:YES];
    NSString *markdown = @"| Area | Notes | Status |\n| :--- | :---- | ----: |\n| Parsing | Handles standard pipe table delimiter row and alignment markers. | 100 |\n| Rendering | Output should stay column-aligned and legible on dark theme. | 95 |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([rendered containsAttachments]);
    XCTAssertTrue([text rangeOfString:@"Row 1"].location == NSNotFound);

    NSTextAttachment *attachment = [self firstAttachmentInRenderedString:rendered];
    XCTAssertNotNil(attachment);
    if (attachment != nil) {
        id cell = [attachment attachmentCell];
        if (cell != nil && [cell respondsToSelector:@selector(cellSize)]) {
            NSSize size = [cell cellSize];
            XCTAssertTrue(size.width > 220.0);
        }
    }
}

- (void)testPipeTableCellInlineLinkIsClickableText
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:1200.0];
    NSString *markdown = @"| Label | Link |\n| --- | --- |\n| Repo | [ObjcMarkdown](https://github.com/) |";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSUInteger link = [[rendered string] rangeOfString:@"ObjcMarkdown"].location;
    XCTAssertTrue(link != NSNotFound);
    id value = [rendered attribute:NSLinkAttributeName atIndex:link effectiveRange:NULL];
    XCTAssertNotNil(value);
    XCTAssertTrue([[value description] hasPrefix:@"https://github.com"]);
}

- (void)testInlineMathDollarsAreStyled
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"Inline math: $a^2+b^2=c^2$.";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"$a^2+b^2=c^2$"].location == NSNotFound);

    if ([rendered containsAttachments]) {
        NSString *attachmentMarker = [NSString stringWithCharacters:(unichar[]){NSAttachmentCharacter} length:1];
        NSRange attachmentRange = [text rangeOfString:attachmentMarker];
        XCTAssertTrue(attachmentRange.location != NSNotFound);
        if (attachmentRange.location != NSNotFound) {
            NSDictionary *attrs = [rendered attributesAtIndex:attachmentRange.location effectiveRange:NULL];
            NSTextAttachment *attachment = [attrs objectForKey:NSAttachmentAttributeName];
            XCTAssertNotNil(attachment);
            if (attachment != nil) {
                id cell = [attachment attachmentCell];
                if (cell != nil && [cell respondsToSelector:@selector(cellSize)]) {
                    NSSize cellSize = [cell cellSize];
                    XCTAssertTrue(cellSize.width > 0.0);
                    XCTAssertTrue(cellSize.height > 0.0);
                }
            }
        }
    } else {
        NSRange formulaRange = [text rangeOfString:@"a^2+b^2=c^2"];
        XCTAssertTrue(formulaRange.location != NSNotFound);
        if (formulaRange.location != NSNotFound) {
            NSDictionary *formulaAttrs = [rendered attributesAtIndex:formulaRange.location effectiveRange:NULL];
            NSColor *background = [formulaAttrs objectForKey:NSBackgroundColorAttributeName];
            XCTAssertNotNil(background);
        }
    }
}

- (void)testDisplayMathDollarsAreStyled
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"$$\\int_0^1 x^2 dx$$";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"$$"].location == NSNotFound);

    if ([rendered containsAttachments]) {
        NSString *attachmentMarker = [NSString stringWithCharacters:(unichar[]){NSAttachmentCharacter} length:1];
        NSRange attachmentRange = [text rangeOfString:attachmentMarker];
        XCTAssertTrue(attachmentRange.location != NSNotFound);
        if (attachmentRange.location != NSNotFound) {
            NSDictionary *attrs = [rendered attributesAtIndex:attachmentRange.location effectiveRange:NULL];
            NSTextAttachment *attachment = [attrs objectForKey:NSAttachmentAttributeName];
            XCTAssertNotNil(attachment);
            if (attachment != nil) {
                id cell = [attachment attachmentCell];
                if (cell != nil && [cell respondsToSelector:@selector(cellSize)]) {
                    NSSize cellSize = [cell cellSize];
                    XCTAssertTrue(cellSize.width > 0.0);
                    XCTAssertTrue(cellSize.height > 0.0);
                }
            }
        }
    } else {
        XCTAssertTrue([text rangeOfString:@"\\int_0^1 x^2 dx"].location == NSNotFound);
        NSRange formulaRange = [text rangeOfString:@"\u222b_0^1 x^2 dx"];
        XCTAssertTrue(formulaRange.location != NSNotFound);
        if (formulaRange.location != NSNotFound) {
            NSDictionary *formulaAttrs = [rendered attributesAtIndex:formulaRange.location effectiveRange:NULL];
            NSColor *background = [formulaAttrs objectForKey:NSBackgroundColorAttributeName];
            XCTAssertNotNil(background);
        }
    }
}

- (void)testStyledDisplayMathKeepsSourceForCopy
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *source = @"x^2 + y^2 = z^2";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        [NSString stringWithFormat:@"$$\n%@\n$$", source]];
    NSRange range = [[rendered string] rangeOfString:source];
    XCTAssertNotEqual(range.location, NSNotFound);
    if (range.location == NSNotFound) {
        return;
    }
    XCTAssertNil([rendered attribute:OMRenderedObjectAttributeName
                              atIndex:range.location effectiveRange:NULL]);
    XCTAssertEqualObjects([rendered attribute:OMMarkdownRendererDisplayMathSourceAttributeName
                                      atIndex:range.location effectiveRange:NULL], source);
}

- (void)testCurrencyTextIsNotParsedAsMath
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"Price is $5 and tip is $2.";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"$5 and tip is $2"].location != NSNotFound);
}

- (void)testDisplayMathAcrossLinesIsStyled
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"$$\n\\int_0^1 x^2 dx\n$$";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"$$"].location == NSNotFound);

    if ([rendered containsAttachments]) {
        NSString *attachmentMarker = [NSString stringWithCharacters:(unichar[]){NSAttachmentCharacter} length:1];
        NSRange attachmentRange = [text rangeOfString:attachmentMarker];
        XCTAssertTrue(attachmentRange.location != NSNotFound);
        if (attachmentRange.location != NSNotFound) {
            NSDictionary *attrs = [rendered attributesAtIndex:attachmentRange.location effectiveRange:NULL];
            NSTextAttachment *attachment = [attrs objectForKey:NSAttachmentAttributeName];
            XCTAssertNotNil(attachment);
            if (attachment != nil) {
                id cell = [attachment attachmentCell];
                if (cell != nil && [cell respondsToSelector:@selector(cellSize)]) {
                    NSSize cellSize = [cell cellSize];
                    XCTAssertTrue(cellSize.width > 0.0);
                    XCTAssertTrue(cellSize.height > 0.0);
                }
            }
        }
    } else {
        XCTAssertTrue([text rangeOfString:@"\\int_0^1 x^2 dx"].location == NSNotFound);
        NSRange formulaRange = [text rangeOfString:@"\u222b_0^1 x^2 dx"];
        XCTAssertTrue(formulaRange.location != NSNotFound);
        if (formulaRange.location != NSNotFound) {
            NSDictionary *formulaAttrs = [rendered attributesAtIndex:formulaRange.location effectiveRange:NULL];
            NSColor *background = [formulaAttrs objectForKey:NSBackgroundColorAttributeName];
            XCTAssertNotNil(background);
        }
    }
}

- (void)testToolSearchFollowsPATHThenThePlatformsInstallDirectories
{
    NSArray *directories = OMExecutableSearchDirectories(@"/opt/tools/bin:/usr/bin::/opt/tools/bin");
    XCTAssertEqualObjects([directories objectAtIndex:0], @"/opt/tools/bin");
    XCTAssertEqualObjects([directories objectAtIndex:1], @"/usr/bin");
    XCTAssertEqual([directories indexOfObject:@"/opt/tools/bin" inRange:NSMakeRange(1, [directories count] - 1)],
                   (NSUInteger)NSNotFound);
    XCTAssertTrue([OMExecutableSearchDirectories(nil) containsObject:@"/usr/bin"]);
}

// Windows math PNGs (dvipng -bg Transparent, read through GDI+) come as
// straight-alpha BGRA; the rep they go into is premultiplied. Copied as they
// were, the transparent background (white, alpha 0) drew as a white patch
// on a dark page (#324).
- (void)testWindowsMathPixelsArePremultipliedForTheBitmapRep
{
    const unsigned char bgra[16] = {
        255, 255, 255, 0,     // transparent background: white, alpha 0
        0, 0, 0, 255,         // opaque black ink
        230, 237, 243, 128,   // half-covered light ink (#f3ede6 as BGRA)
        10, 20, 30, 255       // opaque colour: channels swapped, kept
    };
    unsigned char rgba[16];
    memset(rgba, 0xAA, sizeof(rgba));
    OMMathPremultipliedRGBAFromBGRA(bgra, 8, rgba, 8, 2, 2);

    const unsigned char expected[16] = {
        0, 0, 0, 0,
        0, 0, 0, 255,
        122, 119, 115, 128,
        30, 20, 10, 255
    };
    for (NSUInteger i = 0; i < 16; i++) {
        XCTAssertEqual(rgba[i], expected[i], @"byte %lu", (unsigned long)i);
    }
}

- (void)testWindowsMathPixelsHonourTheSourceAndDestinationStrides
{
    // Two 1-pixel rows, the source padded to 8 bytes a row, the destination to 12.
    const unsigned char bgra[16] = {
        255, 0, 0, 255,   9, 9, 9, 9,
        0, 0, 255, 255,   9, 9, 9, 9
    };
    unsigned char rgba[24];
    memset(rgba, 0xAA, sizeof(rgba));
    OMMathPremultipliedRGBAFromBGRA(bgra, 8, rgba, 12, 1, 2);
    XCTAssertEqual(rgba[0], 0);
    XCTAssertEqual(rgba[2], 255);
    XCTAssertEqual(rgba[4], 0xAA, @"padding past the row is left alone");
    XCTAssertEqual(rgba[12], 255);
    XCTAssertEqual(rgba[14], 0);
}

- (void)testDvipngForegroundIsTheMathInk
{
    XCTAssertEqualObjects(OMMathDvipngColorSpec(@"#e6edf3"), @"rgb 0.902 0.929 0.953");
    XCTAssertEqualObjects(OMMathDvipngColorSpec(@"#ffffff"), @"rgb 1.000 1.000 1.000");
    XCTAssertNil(OMMathDvipngColorSpec(nil));
    XCTAssertNil(OMMathDvipngColorSpec(@"e6edf3"));
    XCTAssertNil(OMMathDvipngColorSpec(@"#e6edfz"));
    XCTAssertNil(OMMathDvipngColorSpec(@"#fff"));
}

// Draws a 2x1 BGRA formula image over a dark page and returns the page's
// pixels; premultiply NO copies the pixels as 0.2.6 did (#324).
static NSBitmapImageRep *OMTestMathOverDarkPage(const unsigned char *bgra, BOOL premultiply)
{
    NSBitmapImageRep *formula = [[[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:2 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4
                        hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:8 bitsPerPixel:32] autorelease];
    unsigned char *data = [formula bitmapData];
    if (premultiply) {
        OMMathPremultipliedRGBAFromBGRA(bgra, 8, data, 8, 2, 1);
    } else {
        for (NSUInteger i = 0; i < 8; i += 4) {
            data[i] = bgra[i + 2];
            data[i + 1] = bgra[i + 1];
            data[i + 2] = bgra[i];
            data[i + 3] = bgra[i + 3];
        }
    }

    NSBitmapImageRep *page = [[[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:2 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4
                        hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:8 bitsPerPixel:32] autorelease];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:page];
    if (context == nil) {
        return nil;
    }
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:context];
    [[NSColor colorWithCalibratedRed:0.05 green:0.07 blue:0.09 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0, 0, 2, 1));
    NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(2, 1)] autorelease];
    [image addRepresentation:formula];
    [image drawInRect:NSMakeRect(0, 0, 2, 1) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1.0];
    [context flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    return page;
}

// What the user sees: the converted formula image over a dark page leaves
// the page dark where the formula has no ink.
- (void)testWindowsMathImageLeavesADarkPageDarkOutsideTheInk
{
    const unsigned char bgra[8] = { 255, 255, 255, 0,   243, 237, 230, 255 };
    NSBitmapImageRep *page = OMTestMathOverDarkPage(bgra, YES);
    unsigned char *pixels = [page bitmapData];
    if (page == nil || pixels == NULL || (pixels[4] == 0 && pixels[7] == 0)) {
        // GNUstep may leave a bitmap context unpainted (AGENTS.md); nothing to check then.
        NSLog(@"#324 drawing check skipped: the bitmap context drew nothing");
        return;
    }
    NSBitmapImageRep *straight = OMTestMathOverDarkPage(bgra, NO);
    unsigned char *straightPixels = [straight bitmapData];
    NSLog(@"#324 transparent pixel over a dark page: premultiplied rgb(%d,%d,%d), straight copy rgb(%d,%d,%d)",
          pixels[0], pixels[1], pixels[2],
          straightPixels != NULL ? straightPixels[0] : -1,
          straightPixels != NULL ? straightPixels[1] : -1,
          straightPixels != NULL ? straightPixels[2] : -1);
    XCTAssertLessThan(pixels[0], 40, @"background pixel stays dark, not white");
    XCTAssertLessThan(pixels[1], 40);
    XCTAssertGreaterThan(pixels[4], 200, @"ink pixel is the light ink");
}

#if defined(__APPLE__)
// Opened from the Finder, the app's PATH is launchd's, without MacTeX or
// Homebrew; math via LaTeX must find them anyway (#244).
- (void)testFromTheFinderToolSearchFindsMacTeXHomebrewAndMacPorts
{
    NSArray *directories = OMExecutableSearchDirectories(@"/usr/bin:/bin:/usr/sbin:/sbin");
    XCTAssertTrue([directories containsObject:@"/Library/TeX/texbin"]);
    XCTAssertTrue([directories containsObject:@"/opt/homebrew/bin"]);
    XCTAssertTrue([directories containsObject:@"/usr/local/bin"]);
    XCTAssertTrue([directories containsObject:@"/opt/local/bin"]);
    XCTAssertEqualObjects([directories subarrayWithRange:NSMakeRange(0, 4)],
                          ([NSArray arrayWithObjects:@"/usr/bin", @"/bin", @"/usr/sbin", @"/sbin", nil]));
}
#endif

- (void)testDisplayMathCasesBlockRendersWithExternalTools
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }

    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSString *markdown = @"$$\nD_{nom,yr} =\n\\begin{cases}\n-\\ln(1 - D_e), & b \\approx 0 \\\\\n\\dfrac{(1 - D_e)^{-b} - 1}{b}, & \\text{otherwise}\n\\end{cases}\n$$";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([rendered containsAttachments]);
    XCTAssertTrue([text rangeOfString:@"\\begin{cases}"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\text{otherwise}"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"D_{nom,yr} ="].location == NSNotFound);
}

- (void)testMathRendersWithoutAnSVGReader
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    /* The Linux packages' GNUstep can't read SVG (#246); the renderer then
       draws dvisvgm's paths itself. OMMathUseBuiltinSVGReader forces that
       here. The formula is unique so no cached image stands in for it. */
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:@"OMMathUseBuiltinSVGReader"];
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"$$\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi} + \\frac{246}{1}$$"];
    [defaults removeObjectForKey:@"OMMathUseBuiltinSVGReader"];
    NSImage *image = nil;
    NSUInteger index = 0;
    while (image == nil && index < [rendered length]) {
        NSRange effective;
        NSTextAttachment *attachment = [rendered attribute:NSAttachmentAttributeName
                                                   atIndex:index
                                            effectiveRange:&effective];
        image = [(id)[attachment attachmentCell] image];
        index = NSMaxRange(effective);
    }
    XCTAssertNotNil(image);
    XCTAssertTrue([image size].width > 10.0 && [image size].height > 5.0);
    BOOL drawnFromPaths = NO;
    for (NSImageRep *rep in [image representations]) {
        drawnFromPaths = drawnFromPaths || [NSStringFromClass([rep class]) isEqualToString:@"OMMathSVGImageRep"];
    }
    XCTAssertTrue(drawnFromPaths);
}

- (void)testDisplayMathWithALargeSVGRenders
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }

    /* dvisvgm writes the SVG to stdout. Eighteen rows of 96 letters, under
       the 2048-character formula limit, make about 160 KB of SVG, more than
       a pipe holds, so it renders only if the output is read while dvisvgm
       runs. */
    NSString *letters = @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRST";
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < 18; i++) {
        [rows addObject:letters];
    }
    NSString *markdown = [NSString stringWithFormat:@"$$\n\\begin{array}{l}\n%@\n\\end{array}\n$$\n",
                          [rows componentsJoinedByString:@" \\\\\n"]];

    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSDate *start = [NSDate date];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);
    XCTAssertTrue([rendered containsAttachments]);
    XCTAssertTrue([[rendered string] rangeOfString:@"begin{array}"].location == NSNotFound);
    XCTAssertTrue(-[start timeIntervalSinceNow] < 8.0, @"took %.1f s", -[start timeIntervalSinceNow]);
}

- (void)testDisplayMathBlockSurvivesSetextHeadingInterpretation
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }

    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSString *markdown = @"$$\nV_{gas}(m) =\n\\frac{Q_i}{a_i (b - 1)}\n\\left(\n(1 + b a_i (m+1))^{\\frac{b-1}{b}}\n-\n(1 + b a_i m)^{\\frac{b-1}{b}}\n\\right)\n$$";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([rendered containsAttachments]);
    XCTAssertTrue([text rangeOfString:@"$$"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"V_{gas}(m) ="].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\frac{Q_i}{a_i (b - 1)}"].location == NSNotFound);
}

- (void)testDisplayMathBlockSurvivesInlineEmphasisParsing
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }

    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSString *markdown = @"$$\nV_{tail} =\n\\int_{t_0}^{t_1} q^* e^{-a_{lim}\\tau}\\,d\\tau\n=\n\\begin{cases}\nq^*(t_1 - t_0), & a_{lim} \\approx 0 \\\\\n-\\dfrac{q^*}{a_{lim}}\\left(e^{-a_{lim} t_1} - e^{-a_{lim} t_0}\\right), & \\text{otherwise}\n\\end{cases}\n$$";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([rendered containsAttachments]);
    XCTAssertTrue([text rangeOfString:@"$$"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"V_{tail} ="].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\begin{cases}"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"q^*"].location == NSNotFound);
}

- (void)testInlineHTMLIsRenderedAsText
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setInlineHTMLPolicy:OMMarkdownHTMLPolicyRenderAsText];
    [options setBlockHTMLPolicy:OMMarkdownHTMLPolicyRenderAsText];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];
    NSString *markdown = @"Before <span class=\"hot\">inline</span> after.";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"<span class=\"hot\">inline</span>"].location != NSNotFound);
}

- (void)testBlockHTMLIsRenderedAsText
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setInlineHTMLPolicy:OMMarkdownHTMLPolicyRenderAsText];
    [options setBlockHTMLPolicy:OMMarkdownHTMLPolicyRenderAsText];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];
    NSString *markdown = @"<div>Block HTML</div>\n\nTail.";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"<div>Block HTML</div>"].location != NSNotFound);
}

- (void)testImageNodeRendersAttachmentOrDescriptiveFallback
{
    NSString *path = [self writeTemporaryImage];
    NSString *markdown = [NSString stringWithFormat:@"Image: ![tiny-square](%@)", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:420.0];

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    if ([rendered containsAttachments]) {
        NSString *attachmentMarker = [NSString stringWithCharacters:(unichar[]){NSAttachmentCharacter} length:1];
        NSRange attachmentRange = [text rangeOfString:attachmentMarker];
        XCTAssertTrue(attachmentRange.location != NSNotFound);
    } else {
        XCTAssertTrue([text rangeOfString:@"[image: tiny-square]"].location != NSNotFound);
    }
    XCTAssertTrue([text rangeOfString:@"[image]"].location == NSNotFound);
    [self removeFileIfPresent:path];
}

- (void)testImageAttachmentScalesWithDocumentZoom
{
    NSString *path = [self writeTemporaryImage];
    NSString *markdown = [NSString stringWithFormat:@"![tiny-square](%@)", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:420.0];

    NSArray *zoomValues = [NSArray arrayWithObjects:
        [NSNumber numberWithDouble:0.5],
        [NSNumber numberWithDouble:1.0],
        [NSNumber numberWithDouble:2.0],
        nil];
    NSArray *expectedSizes = [NSArray arrayWithObjects:
        [NSValue valueWithSize:NSMakeSize(4.0, 4.0)],
        [NSValue valueWithSize:NSMakeSize(8.0, 8.0)],
        [NSValue valueWithSize:NSMakeSize(16.0, 16.0)],
        nil];

    NSUInteger index = 0;
    for (; index < [zoomValues count]; index++) {
        [renderer setZoomScale:[[zoomValues objectAtIndex:index] doubleValue]];
        NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
        NSTextAttachment *attachment = [self firstAttachmentInRenderedString:rendered];
        XCTAssertNotNil(attachment);
        id cell = [attachment attachmentCell];
        XCTAssertNotNil(cell);
        if (cell != nil && [cell respondsToSelector:@selector(cellSize)]) {
            NSSize actualSize = [cell cellSize];
            NSSize expectedSize = [[expectedSizes objectAtIndex:index] sizeValue];
            XCTAssertEqualWithAccuracy(actualSize.width, expectedSize.width, 0.01);
            XCTAssertEqualWithAccuracy(actualSize.height, expectedSize.height, 0.01);
        }
    }
    [self removeFileIfPresent:path];
}

- (void)testZoomedImageAttachmentFitsPreviewWidthAndPreservesAspectRatio
{
    NSString *path = [self writeTemporaryImageWithSize:NSMakeSize(200.0, 100.0)];
    NSString *markdown = [NSString stringWithFormat:@"![wide-image](%@)", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:100.0];
    [renderer setZoomScale:2.0];

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSTextAttachment *attachment = [self firstAttachmentInRenderedString:rendered];
    XCTAssertNotNil(attachment);
    id cell = [attachment attachmentCell];
    XCTAssertNotNil(cell);
    if (cell != nil && [cell respondsToSelector:@selector(cellSize)]) {
        NSSize size = [cell cellSize];
        XCTAssertEqualWithAccuracy(size.width, 52.0, 0.01);
        XCTAssertEqualWithAccuracy(size.height, 26.0, 0.01);
        XCTAssertEqualWithAccuracy(size.width / size.height, 2.0, 0.01);
    }
    [self removeFileIfPresent:path];
}

- (void)testLargePictureIsScaledOnceToItsDisplaySize
{
    NSString *path = [self writeTemporaryImageWithSize:NSMakeSize(400.0, 200.0)];
    NSString *markdown = [NSString stringWithFormat:@"![big](%@)", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:124.0];

    NSTextAttachment *attachment = [self firstAttachmentInRenderedString:[renderer attributedStringFromMarkdown:markdown]];
    NSImage *image = [(NSCell *)[attachment attachmentCell] image];
    XCTAssertNotNil(image);
    XCTAssertEqualWithAccuracy([image size].width, 100.0, 0.01);
    XCTAssertEqualWithAccuracy([image size].height, 50.0, 0.01);
    // Its pixels are the picture's, at the display size.
    NSBitmapImageRep *bitmap = nil;
    for (NSImageRep *rep in [image representations]) {
        if ([rep isKindOfClass:[NSBitmapImageRep class]]) {
            bitmap = (NSBitmapImageRep *)rep;
        }
    }
    XCTAssertNotNil(bitmap);
    XCTAssertEqual([bitmap pixelsWide], (NSInteger)100);
    XCTAssertEqual([bitmap pixelsHigh], (NSInteger)50);
    // The colour as saved: macOS colour-manages -lockFocus drawing, so the
    // file holds the fill in its own colour space, not the values given.
    NSBitmapImageRep *original = (NSBitmapImageRep *)[NSBitmapImageRep imageRepWithContentsOfFile:path];
    NSColor *expected = [[original colorAtX:200 y:100] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    NSColor *pixel = [[bitmap colorAtX:50 y:25] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    XCTAssertNotNil(expected);
    XCTAssertEqualWithAccuracy([pixel redComponent], [expected redComponent], 0.02);
    XCTAssertEqualWithAccuracy([pixel greenComponent], [expected greenComponent], 0.02);
    XCTAssertEqualWithAccuracy([pixel blueComponent], [expected blueComponent], 0.02);
    XCTAssertEqualWithAccuracy([pixel alphaComponent], 1.0, 0.01);
    [self removeFileIfPresent:path];
}

- (void)testMathPolicyDisabledPreservesDollarSyntax
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyDisabled];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];

    NSString *markdown = @"Inline math stays literal: $a+b=c$.";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);
    XCTAssertTrue([[rendered string] rangeOfString:@"$a+b=c$"].location != NSNotFound);
}

- (void)testLocalImageDependenciesUseCommonMarkResolution
{
    NSURL *base = [NSURL fileURLWithPath:OMTestAbsolutePath(@"/tmp/markdown-images") isDirectory:YES];
    NSString *markdown = @"![inline](images/a%20b.png)\n![reference][pic]\n"
                          @"![duplicate](images/a%20b.png)\n![remote](https://example.com/image.png)\n"
                          @"`![code](ignored.png)`\n\n```\n![fenced](ignored-too.png)\n```\n\n"
                          @"[pic]: ../missing.png\n";
    NSArray *urls = [OMMarkdownRenderer localImageURLsInMarkdown:markdown baseURL:base];
    XCTAssertEqual([urls count], (NSUInteger)2);
    XCTAssertEqualObjects([[[urls objectAtIndex:0] path] stringByStandardizingPath], OMTestAbsolutePath(@"/tmp/markdown-images/images/a b.png"));
    XCTAssertEqualObjects([[[urls objectAtIndex:1] path] stringByStandardizingPath], OMTestAbsolutePath(@"/tmp/missing.png"));
}

- (void)testLocalImageReplacementAndDeletionAreVisibleOnRerender
{
    NSString *path = [self writeTemporaryImage];
    NSString *replacement = [self writeTemporaryImageWithSize:NSMakeSize(32.0, 16.0)];
    NSString *markdown = [NSString stringWithFormat:@"![changing](%@)", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:420.0];
    NSTextAttachment *original = [self firstAttachmentInRenderedString:[renderer attributedStringFromMarkdown:markdown]];
    XCTAssertNotNil(original);
    XCTAssertTrue([[NSData dataWithContentsOfFile:replacement] writeToFile:path atomically:YES]);
    NSTextAttachment *updated = [self firstAttachmentInRenderedString:[renderer attributedStringFromMarkdown:markdown]];
    XCTAssertNotNil(updated);
    NSSize size = [[updated attachmentCell] cellSize];
    XCTAssertEqualWithAccuracy(size.width, 32.0, 0.01);
    XCTAssertEqualWithAccuracy(size.height, 16.0, 0.01);
    [self removeFileIfPresent:path];
    NSAttributedString *missing = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNil([self firstAttachmentInRenderedString:missing]);
    XCTAssertTrue([[missing string] rangeOfString:@"[image: changing]"].location != NSNotFound);
    [self removeFileIfPresent:replacement];
}

- (void)testStyledMathFallbackNormalizesCommonTeXCommands
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyStyledText];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];

    NSString *markdown = @"Inline math: $\\Delta = \\frac{P(A \\cap B)}{P(B)}$, $\\alpha + \\beta$, $\\sqrt{2}$, and $P(A \\mid B)$.";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"\\Delta"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\frac"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\cap"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\alpha"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\beta"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\sqrt"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\\mid"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\u0394 = (P(A \u2229 B))/(P(B))"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\u03b1 + \u03b2"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\u221a(2)"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"P(A | B)"].location != NSNotFound);
}

#if defined(GNUSTEP)
- (void)testStyledMathSymbolsDrawInAFontThatHasThem
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyStyledText];
    /* Noto Sans Mono has no integral sign; GNUstep doesn't fall back per glyph. */
    NSString *themePath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"om-math-font-theme.toml"];
    [@"[code]\nfont_family = \"NotoSansMono-Regular\"\n" writeToFile:themePath
                                                          atomically:YES
                                                            encoding:NSUTF8StringEncoding
                                                               error:NULL];
    OMTheme *theme = [OMTheme themeWithContentsOfFile:themePath error:NULL];
    [[NSFileManager defaultManager] removeItemAtPath:themePath error:NULL];
    XCTAssertNotNil(theme);
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:theme
                                                                parsingOptions:options] autorelease];

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"Inline $\\int_0^1 x\\,dx \\le \\infty$.\n\n$$\n\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}\n$$\n"];
    NSString *text = [rendered string];
    BOOL anyFontHasIntegral = NO;
    NSArray *names = [NSArray arrayWithObjects:@"DejaVuSansMono", @"DejaVuSans", @"LiberationMono",
                                               @"CambriaMath", @"SegoeUISymbol", nil];
    for (NSString *name in names) {
        NSFont *candidate = [NSFont fontWithName:name size:12.0];
        if ([[candidate coveredCharacterSet] characterIsMember:0x222B]) {
            anyFontHasIntegral = YES;
        }
    }

    NSUInteger integrals = 0;
    for (NSUInteger i = 0; i < [text length]; i++) {
        unichar ch = [text characterAtIndex:i];
        if (ch != 0x222B && ch != 0x221E && ch != 0x221A && ch != 0x2264) {
            continue;
        }
        if (ch == 0x222B) {
            integrals += 1;
        }
        NSFont *font = [rendered attribute:NSFontAttributeName atIndex:i effectiveRange:NULL];
        NSCharacterSet *covered = [font coveredCharacterSet];
        if (covered != nil && anyFontHasIntegral && ch == 0x222B) {
            XCTAssertTrue([covered characterIsMember:ch], @"U+%04X drawn in %@", ch, [font fontName]);
        }
    }
    XCTAssertEqual(integrals, (NSUInteger)2);
}
#endif

- (void)testHTMLPolicyIgnoreDropsInlineAndBlockHTML
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setInlineHTMLPolicy:OMMarkdownHTMLPolicyIgnore];
    [options setBlockHTMLPolicy:OMMarkdownHTMLPolicyIgnore];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];

    NSString *markdown = @"Before <span>inline</span> after.\n\n<div>Block</div>\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"<span>"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"<div>Block</div>"].location == NSNotFound);
}

- (void)testRelativeLinkResolvesAgainstBaseURL
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    NSURL *baseURL = [NSURL fileURLWithPath:@"/tmp/objcmarkdown-link-base" isDirectory:YES];
    [options setBaseURL:baseURL];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Open [notes](notes.md)."];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange notesRange = [text rangeOfString:@"notes"];
    XCTAssertTrue(notesRange.location != NSNotFound);
    if (notesRange.location != NSNotFound) {
        NSDictionary *attrs = [rendered attributesAtIndex:notesRange.location effectiveRange:NULL];
        NSURL *link = [attrs objectForKey:NSLinkAttributeName];
        XCTAssertNotNil(link);
        if (link != nil) {
            XCTAssertTrue([[link absoluteString] hasSuffix:@"/tmp/objcmarkdown-link-base/notes.md"]);
        }
    }
}

- (void)testDisallowedLinkSchemeDoesNotSetLinkAttribute
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Blocked [script](javascript:alert(1))."];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange range = [text rangeOfString:@"script"];
    XCTAssertTrue(range.location != NSNotFound);
    if (range.location != NSNotFound) {
        NSDictionary *attrs = [rendered attributesAtIndex:range.location effectiveRange:NULL];
        id link = [attrs objectForKey:NSLinkAttributeName];
        XCTAssertNil(link);
    }
}

- (void)testAllowedMailtoLinkRetainsLinkAttribute
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Email [me](mailto:test@example.com)."];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange range = [text rangeOfString:@"me"];
    XCTAssertTrue(range.location != NSNotFound);
    if (range.location != NSNotFound) {
        NSDictionary *attrs = [rendered attributesAtIndex:range.location effectiveRange:NULL];
        NSURL *link = [attrs objectForKey:NSLinkAttributeName];
        XCTAssertNotNil(link);
        if (link != nil) {
            XCTAssertEqualObjects([[link scheme] lowercaseString], @"mailto");
        }
    }
}

- (void)testRemoteImageFirstPassUsesFallbackWithoutBlockingRender
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setAllowRemoteImages:YES];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    [renderer setLayoutWidth:420.0];
    NSString *remoteURL = [self uniqueRemoteImageURLString];
    NSString *markdown = [NSString stringWithFormat:@"Remote ![remote-alt](%@)", remoteURL];

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);
    XCTAssertFalse([rendered containsAttachments]);
    XCTAssertTrue([[rendered string] rangeOfString:@"[image: remote-alt]"].location != NSNotFound);
}

- (void)testBlockAnchorsExposeSourceLineMapping
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"# Title\n\nalpha\n\nalpha\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange firstAlpha = [text rangeOfString:@"alpha"];
    XCTAssertTrue(firstAlpha.location != NSNotFound);
    NSRange secondAlpha = [text rangeOfString:@"alpha"
                                      options:0
                                        range:NSMakeRange(NSMaxRange(firstAlpha),
                                                          [text length] - NSMaxRange(firstAlpha))];
    XCTAssertTrue(secondAlpha.location != NSNotFound);

    NSArray *anchors = [renderer blockAnchors];
    XCTAssertTrue([anchors count] > 0);

    BOOL mappedFirstAlphaLine = NO;
    BOOL mappedSecondAlphaLine = NO;
    for (NSDictionary *anchor in anchors) {
        NSNumber *sourceStart = [anchor objectForKey:OMMarkdownRendererAnchorSourceStartLineKey];
        NSNumber *sourceEnd = [anchor objectForKey:OMMarkdownRendererAnchorSourceEndLineKey];
        NSNumber *targetStart = [anchor objectForKey:OMMarkdownRendererAnchorTargetStartKey];
        NSNumber *targetLength = [anchor objectForKey:OMMarkdownRendererAnchorTargetLengthKey];
        if (sourceStart == nil || sourceEnd == nil || targetStart == nil || targetLength == nil) {
            continue;
        }
        if ([sourceStart integerValue] != [sourceEnd integerValue]) {
            continue;
        }

        NSUInteger rangeStart = [targetStart unsignedIntegerValue];
        NSUInteger rangeLength = [targetLength unsignedIntegerValue];
        if (rangeLength == 0) {
            continue;
        }
        NSRange range = NSMakeRange(rangeStart, rangeLength);
        NSInteger line = [sourceStart integerValue];
        if (line == 3 && NSLocationInRange(firstAlpha.location, range)) {
            mappedFirstAlphaLine = YES;
        }
        if (line == 5 && NSLocationInRange(secondAlpha.location, range)) {
            mappedSecondAlphaLine = YES;
        }
    }

    XCTAssertTrue(mappedFirstAlphaLine);
    XCTAssertTrue(mappedSecondAlphaLine);
}

- (void)testObjectiveCCodeBlockSyntaxHighlightingAppliesDistinctTokenColors
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```objc\nint main(void) {\n  // note\n  return 42;\n}\n```";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange plainRange = [text rangeOfString:@"main"];
    NSRange keywordRange = [text rangeOfString:@"return"];
    NSRange commentRange = [text rangeOfString:@"// note"];
    XCTAssertTrue(plainRange.location != NSNotFound);
    XCTAssertTrue(keywordRange.location != NSNotFound);
    XCTAssertTrue(commentRange.location != NSNotFound);

    if (plainRange.location == NSNotFound ||
        keywordRange.location == NSNotFound ||
        commentRange.location == NSNotFound) {
        return;
    }

    NSDictionary *plainAttrs = [rendered attributesAtIndex:plainRange.location effectiveRange:NULL];
    NSDictionary *keywordAttrs = [rendered attributesAtIndex:keywordRange.location effectiveRange:NULL];
    NSDictionary *commentAttrs = [rendered attributesAtIndex:commentRange.location effectiveRange:NULL];

    NSColor *plainColor = [plainAttrs objectForKey:NSForegroundColorAttributeName];
    NSColor *keywordColor = [keywordAttrs objectForKey:NSForegroundColorAttributeName];
    NSColor *commentColor = [commentAttrs objectForKey:NSForegroundColorAttributeName];
    XCTAssertNotNil(plainColor);
    XCTAssertNotNil(keywordColor);
    XCTAssertNotNil(commentColor);
    XCTAssertFalse([plainColor isEqual:keywordColor]);
    XCTAssertFalse([keywordColor isEqual:commentColor]);
}

- (void)testCodeBlockSyntaxHighlightingCanBeDisabledByParsingOption
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setCodeSyntaxHighlightingEnabled:NO];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSString *markdown = @"```objc\nint main(void) {\n  // note\n  return 42;\n}\n```";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange plainRange = [text rangeOfString:@"main"];
    NSRange keywordRange = [text rangeOfString:@"return"];
    NSRange commentRange = [text rangeOfString:@"// note"];
    XCTAssertTrue(plainRange.location != NSNotFound);
    XCTAssertTrue(keywordRange.location != NSNotFound);
    XCTAssertTrue(commentRange.location != NSNotFound);

    if (plainRange.location == NSNotFound ||
        keywordRange.location == NSNotFound ||
        commentRange.location == NSNotFound) {
        return;
    }

    NSDictionary *plainAttrs = [rendered attributesAtIndex:plainRange.location effectiveRange:NULL];
    NSDictionary *keywordAttrs = [rendered attributesAtIndex:keywordRange.location effectiveRange:NULL];
    NSDictionary *commentAttrs = [rendered attributesAtIndex:commentRange.location effectiveRange:NULL];

    NSColor *plainColor = [plainAttrs objectForKey:NSForegroundColorAttributeName];
    NSColor *keywordColor = [keywordAttrs objectForKey:NSForegroundColorAttributeName];
    NSColor *commentColor = [commentAttrs objectForKey:NSForegroundColorAttributeName];
    XCTAssertNotNil(plainColor);
    XCTAssertNotNil(keywordColor);
    XCTAssertNotNil(commentColor);
    XCTAssertTrue([plainColor isEqual:keywordColor]);
    XCTAssertTrue([keywordColor isEqual:commentColor]);
}

- (void)testSQLCodeBlockSyntaxHighlightingAppliesDistinctTokenColors
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```sql\nSELECT id FROM users WHERE id = 42;\n-- note\n```";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange keywordRange = [text rangeOfString:@"SELECT"];
    NSRange plainRange = [text rangeOfString:@"users"];
    NSRange commentRange = [text rangeOfString:@"-- note"];
    XCTAssertTrue(keywordRange.location != NSNotFound);
    XCTAssertTrue(plainRange.location != NSNotFound);
    XCTAssertTrue(commentRange.location != NSNotFound);
    if (keywordRange.location == NSNotFound ||
        plainRange.location == NSNotFound ||
        commentRange.location == NSNotFound) {
        return;
    }

    NSColor *keywordColor = [[rendered attributesAtIndex:keywordRange.location effectiveRange:NULL] objectForKey:NSForegroundColorAttributeName];
    NSColor *plainColor = [[rendered attributesAtIndex:plainRange.location effectiveRange:NULL] objectForKey:NSForegroundColorAttributeName];
    NSColor *commentColor = [[rendered attributesAtIndex:commentRange.location effectiveRange:NULL] objectForKey:NSForegroundColorAttributeName];
    XCTAssertNotNil(keywordColor);
    XCTAssertNotNil(plainColor);
    XCTAssertNotNil(commentColor);
    XCTAssertFalse([keywordColor isEqual:plainColor]);
    XCTAssertFalse([keywordColor isEqual:commentColor]);
}

- (void)testYAMLCodeBlockSyntaxHighlightingAppliesDistinctTokenColors
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```yaml\nname: example\ncount: 42\n# note\n```";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(rendered);

    NSString *text = [rendered string];
    NSRange keyRange = [text rangeOfString:@"name:"];
    NSRange plainRange = [text rangeOfString:@"example"];
    NSRange commentRange = [text rangeOfString:@"# note"];
    XCTAssertTrue(keyRange.location != NSNotFound);
    XCTAssertTrue(plainRange.location != NSNotFound);
    XCTAssertTrue(commentRange.location != NSNotFound);
    if (keyRange.location == NSNotFound ||
        plainRange.location == NSNotFound ||
        commentRange.location == NSNotFound) {
        return;
    }

    NSColor *keyColor = [[rendered attributesAtIndex:keyRange.location effectiveRange:NULL] objectForKey:NSForegroundColorAttributeName];
    NSColor *plainColor = [[rendered attributesAtIndex:plainRange.location effectiveRange:NULL] objectForKey:NSForegroundColorAttributeName];
    NSColor *commentColor = [[rendered attributesAtIndex:commentRange.location effectiveRange:NULL] objectForKey:NSForegroundColorAttributeName];
    XCTAssertNotNil(keyColor);
    XCTAssertNotNil(plainColor);
    XCTAssertNotNil(commentColor);
    XCTAssertFalse([keyColor isEqual:plainColor]);
    XCTAssertFalse([keyColor isEqual:commentColor]);
}

- (void)testMathPolicyTransitionsBetweenStyledAndDisabled
{
    NSString *markdown = @"Transition $a^2+b^2=c^2$ sample.";
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];

    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyStyledText];
    [renderer setParsingOptions:options];
    NSAttributedString *styled = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(styled);
    XCTAssertTrue([[styled string] rangeOfString:@"$a^2+b^2=c^2$"].location == NSNotFound);

    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyDisabled];
    [renderer setParsingOptions:options];
    NSAttributedString *disabled = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(disabled);
    XCTAssertTrue([[disabled string] rangeOfString:@"$a^2+b^2=c^2$"].location != NSNotFound);

    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyStyledText];
    [renderer setParsingOptions:options];
    NSAttributedString *styledAgain = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertNotNil(styledAgain);
    XCTAssertTrue([[styledAgain string] rangeOfString:@"$a^2+b^2=c^2$"].location == NSNotFound);
}

- (void)assertRenderState:(NSAttributedString *)rendered
                  variant:(NSString *)variant
                  failures:(NSMutableArray *)failures
{
    NSString *text = rendered != nil ? [rendered string] : @"";
    NSURL *linkURL = [self linkURLInRenderedString:rendered forVisibleText:@"rel"];
    BOOL isVariantA = [variant isEqualToString:@"A"];

    BOOL htmlCorrect = isVariantA
        ? ([text rangeOfString:@"<span class=\"hot\">inline</span>"].location == NSNotFound)
        : ([text rangeOfString:@"<span class=\"hot\">inline</span>"].location != NSNotFound);
    BOOL mathCorrect = isVariantA
        ? ([text rangeOfString:@"$a+b=c$"].location != NSNotFound)
        : ([text rangeOfString:@"$a+b=c$"].location == NSNotFound);
    NSString *expectedSuffix = isVariantA
        ? @"/tmp/objcmarkdown-phase1-a/note.md"
        : @"/tmp/objcmarkdown-phase1-b/note.md";
    BOOL linkUsesBase = (linkURL != nil && [[linkURL absoluteString] hasSuffix:expectedSuffix]);

    if (rendered == nil || !htmlCorrect || !mathCorrect || !linkUsesBase) {
        @synchronized (failures) {
            [failures addObject:[NSString stringWithFormat:@"renderer-%@ mismatch", variant]];
        }
    }
}

- (OMMarkdownRenderer *)rendererForVariant:(NSString *)variant baseURL:(NSURL *)baseURL
{
    BOOL isVariantA = [variant isEqualToString:@"A"];
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setInlineHTMLPolicy:isVariantA ? OMMarkdownHTMLPolicyIgnore : OMMarkdownHTMLPolicyRenderAsText];
    [options setBlockHTMLPolicy:isVariantA ? OMMarkdownHTMLPolicyIgnore : OMMarkdownHTMLPolicyRenderAsText];
    [options setMathRenderingPolicy:isVariantA
        ? OMMarkdownMathRenderingPolicyDisabled
        : OMMarkdownMathRenderingPolicyStyledText];
    [options setBaseURL:baseURL];
    return [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];
}

- (NSString *)crossContaminationMarkdown
{
    return @"# Header\n\nBefore <span class=\"hot\">inline</span> after.\n\nSee [rel](note.md).\n\n```objc\nint value = 42;\n```\n\nInline math: $a+b=c$.\n";
}

- (void)testInterleavedRenderersDoNotCrossContaminateRenderState
{
    NSString *markdown = [self crossContaminationMarkdown];
    NSURL *baseA = [NSURL fileURLWithPath:@"/tmp/objcmarkdown-phase1-a" isDirectory:YES];
    NSURL *baseB = [NSURL fileURLWithPath:@"/tmp/objcmarkdown-phase1-b" isDirectory:YES];
    NSMutableArray *failures = [NSMutableArray array];

    NSUInteger i = 0;
    for (; i < 80; i++) {
        @autoreleasepool {
            OMMarkdownRenderer *rendererA = [self rendererForVariant:@"A" baseURL:baseA];
            OMMarkdownRenderer *rendererB = [self rendererForVariant:@"B" baseURL:baseB];

            // Alternate which renderer goes first so that leaked state from
            // either ordering shows up.
            if ((i % 2) == 0) {
                [self assertRenderState:[rendererA attributedStringFromMarkdown:markdown]
                                variant:@"A"
                               failures:failures];
                [self assertRenderState:[rendererB attributedStringFromMarkdown:markdown]
                                variant:@"B"
                               failures:failures];
            } else {
                [self assertRenderState:[rendererB attributedStringFromMarkdown:markdown]
                                variant:@"B"
                               failures:failures];
                [self assertRenderState:[rendererA attributedStringFromMarkdown:markdown]
                                variant:@"A"
                               failures:failures];
            }

            XCTAssertTrue([[rendererA blockAnchors] count] > 0);
            XCTAssertTrue([[rendererA codeBlockRanges] count] > 0);
            XCTAssertTrue([[rendererB blockAnchors] count] > 0);
            XCTAssertTrue([[rendererB codeBlockRanges] count] > 0);
        }
    }

    XCTAssertEqual([failures count], (NSUInteger)0, @"%@", [failures componentsJoinedByString:@"\n"]);
}

// GNUstep AppKit text objects cannot be built, inspected, or released on several
// threads at once, so a caller doing concurrent work holds OMAppKitGlobalLock
// across everything that touches the rendered string. This checks that the
// documented pattern keeps renderer state isolated.
- (void)testConcurrentRenderersUnderTheSharedLockStayIsolated
{
    NSString *markdown = [self crossContaminationMarkdown];
    NSURL *baseA = [NSURL fileURLWithPath:@"/tmp/objcmarkdown-phase1-a" isDirectory:YES];
    NSURL *baseB = [NSURL fileURLWithPath:@"/tmp/objcmarkdown-phase1-b" isDirectory:YES];
    NSMutableArray *failures = [NSMutableArray array];

    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    NSUInteger iterations = 40;
    NSUInteger i = 0;
    for (; i < iterations; i++) {
        NSUInteger which = 0;
        for (; which < 2; which++) {
            NSString *variant = (which == 0) ? @"A" : @"B";
            NSURL *baseURL = (which == 0) ? baseA : baseB;
            dispatch_group_async(group, queue, ^{
                NSRecursiveLock *lock = OMAppKitGlobalLock();
                [lock lock];
                @try {
                    @autoreleasepool {
                        OMMarkdownRenderer *renderer = [self rendererForVariant:variant baseURL:baseURL];
                        NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
                        [self assertRenderState:rendered variant:variant failures:failures];
                        if ([[renderer blockAnchors] count] == 0 ||
                            [[renderer codeBlockRanges] count] == 0) {
                            @synchronized (failures) {
                                [failures addObject:@"missing anchors or code ranges"];
                            }
                        }
                    }
                } @finally {
                    [lock unlock];
                }
            });
        }
    }

    long waitResult = dispatch_group_wait(group,
                                          dispatch_time(DISPATCH_TIME_NOW, (int64_t)(45 * NSEC_PER_SEC)));
    XCTAssertEqual(waitResult, 0L);
    XCTAssertEqual([failures count], (NSUInteger)0, @"%@", [failures componentsJoinedByString:@"\n"]);
}

- (void)testMathHeavyStyledTextRenderPerformanceGuardrail
{
    NSMutableString *markdown = [NSMutableString string];
    NSUInteger i = 0;
    for (; i < 500; i++) {
        [markdown appendFormat:@"Inline %lu: $x_%lu^2 + y_%lu^2 = z_%lu^2$.\n\n",
                               (unsigned long)i,
                               (unsigned long)i,
                               (unsigned long)i,
                               (unsigned long)i];
        [markdown appendFormat:@"$$\\\\int_0^1 x^%lu dx$$\n\n", (unsigned long)((i % 5) + 1)];
    }

    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyStyledText];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];

    NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSTimeInterval elapsed = [NSDate timeIntervalSinceReferenceDate] - start;

    XCTAssertNotNil(rendered);
    XCTAssertTrue([rendered length] > 0);
    XCTAssertTrue(elapsed < 15.0);
}

- (NSString *)sampleMermaidMarkdown
{
    return @"```mermaid\n"
            "erDiagram\n"
            "    CUSTOMER ||--o{ ORDER : places\n"
            "    ORDER ||--|{ ORDER_ITEM : contains\n"
            "    CUSTOMER {\n"
            "        uuid id PK\n"
            "        text email UK\n"
            "    }\n"
            "```\n";
}

- (void)testMermaidERDiagramRendersAsDrawnAttachment
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];

    NSTextAttachment *attachment = [self firstAttachmentInRenderedString:rendered];
    XCTAssertNotNil(attachment, @"an erDiagram should render as an attachment");
    XCTAssertTrue([[attachment attachmentCell] isKindOfClass:[OMMermaidERDiagramAttachmentCell class]]);

    NSSize cellSize = [[attachment attachmentCell] cellSize];
    XCTAssertTrue(cellSize.width > 0.0 && cellSize.height > 0.0);

    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"CUSTOMER ||--o{ ORDER"].location == NSNotFound,
                  @"diagram source should not also appear as code");
    XCTAssertTrue([text rangeOfString:@"mermaid erDiagram"].location == NSNotFound,
                  @"a diagram that draws should produce no diagnostic");
}

- (void)testDrawnMermaidDiagramIsNotRecordedAsACodeBlock
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    XCTAssertNotNil(rendered);
    XCTAssertEqual([[renderer codeBlockRanges] count], (NSUInteger)0,
                   @"a drawn diagram must not get the code-block background or copy button");
}

- (void)testDrawnMermaidDiagramExposesEveryEntityAndRelationship
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    OMMermaidERDiagramAttachmentCell *cell =
        (OMMermaidERDiagramAttachmentCell *)[[self firstAttachmentInRenderedString:rendered] attachmentCell];

    OMMermaidERDiagramLayout *layout = [cell layout];
    XCTAssertEqual([[layout entityLayouts] count], (NSUInteger)3);
    XCTAssertEqual([[layout edgeLayouts] count], (NSUInteger)2);
    XCTAssertEqual([[[layout layoutForEntityNamed:@"CUSTOMER"] attributeRows] count], (NSUInteger)2);
}

- (void)testMermaidDiagramShrinksToFitANarrowPreviewWidth
{
    OMMarkdownRenderer *wideRenderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [wideRenderer setLayoutWidth:1400.0];
    NSAttributedString *wide = [wideRenderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    OMMermaidERDiagramAttachmentCell *wideCell =
        (OMMermaidERDiagramAttachmentCell *)[[self firstAttachmentInRenderedString:wide] attachmentCell];

    OMMarkdownRenderer *narrowRenderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [narrowRenderer setLayoutWidth:240.0];
    NSAttributedString *narrow = [narrowRenderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    OMMermaidERDiagramAttachmentCell *narrowCell =
        (OMMermaidERDiagramAttachmentCell *)[[self firstAttachmentInRenderedString:narrow] attachmentCell];

    XCTAssertEqualWithAccuracy([wideCell drawScale], 1.0, 0.001,
                               @"a wide column should not shrink the diagram");
    XCTAssertTrue([narrowCell drawScale] < 1.0, @"a narrow column should shrink the diagram");
    XCTAssertTrue([narrowCell cellSize].width < [wideCell cellSize].width);
    XCTAssertTrue([narrowCell cellSize].height < [wideCell cellSize].height);
    XCTAssertTrue([narrowCell drawScale] >= 0.5,
                  @"shrinking stops at the legibility floor rather than continuing");
}

- (void)testMermaidDiagramGrowsWithDocumentZoom
{
    OMMarkdownRenderer *plain = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *plainRendered = [plain attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    NSSize plainSize = [[[self firstAttachmentInRenderedString:plainRendered] attachmentCell] cellSize];

    OMMarkdownRenderer *zoomed = [[[OMMarkdownRenderer alloc] init] autorelease];
    [zoomed setZoomScale:2.0];
    NSAttributedString *zoomedRendered = [zoomed attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    NSSize zoomedSize = [[[self firstAttachmentInRenderedString:zoomedRendered] attachmentCell] cellSize];

    XCTAssertTrue(zoomedSize.width > plainSize.width);
    XCTAssertTrue(zoomedSize.height > plainSize.height);
}

- (void)testMermaidDiagramDrawsIntoAnImageContextWithoutFailing
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    OMMermaidERDiagramAttachmentCell *cell =
        (OMMermaidERDiagramAttachmentCell *)[[self firstAttachmentInRenderedString:rendered] attachmentCell];
    NSSize size = [cell cellSize];

    NSImage *canvas = [[[NSImage alloc] initWithSize:size] autorelease];
    BOOL drew = NO;
    @try {
        [canvas lockFocus];
        [cell drawWithFrame:NSMakeRect(0.0, 0.0, size.width, size.height) inView:nil];
        [canvas unlockFocus];
        drew = YES;
    } @catch (NSException *exception) {
        XCTFail(@"drawing raised %@: %@", [exception name], [exception reason]);
    }
    XCTAssertTrue(drew);
}

- (void)testMalformedMermaidERDiagramAppendsDiagnosticWithSourceLine
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```mermaid\n"
                          "erDiagram\n"
                          "    A {\n"
                          "        lonely\n"
                          "    }\n"
                          "```\n";

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"lonely"].location != NSNotFound,
                  @"diagram source should still render as a code block");
    XCTAssertTrue([text rangeOfString:@"mermaid erDiagram, line 4:"].location != NSNotFound,
                  @"expected a diagnostic naming the failing line, got: %@", text);
    XCTAssertNil([self firstAttachmentInRenderedString:rendered]);
}

- (void)testOversizedMermaidDiagramFallsBackToCodeWithAnExplanation
{
    NSMutableString *markdown = [NSMutableString stringWithString:@"```mermaid\nerDiagram\n"];
    NSUInteger index = 0;
    for (; index <= OMMermaidERLayoutMaximumEntities; index++) {
        [markdown appendFormat:@"    E%lu\n", (unsigned long)index];
    }
    [markdown appendString:@"```\n"];

    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];

    XCTAssertNil([self firstAttachmentInRenderedString:rendered]);
    XCTAssertTrue([text rangeOfString:@"too large to draw"].location != NSNotFound,
                  @"expected an explanation, got: %@", text);
    XCTAssertTrue([[renderer codeBlockRanges] count] > 0,
                  @"the fallback keeps the code block");
}

- (void)testMermaidFlowchartRendersAsDrawnDiagram
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```mermaid\n"
                          "flowchart LR\n"
                          "    A[Start] --> B{Ready?} -->|yes| C([Done])\n"
                          "```\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"flowchart LR"].location == NSNotFound, @"drawn, not shown as code");
    NSArray *objects = [self renderedObjectsInString:rendered];
    XCTAssertEqual([objects count], (NSUInteger)1);
    OMRenderedObject *diagram = [objects firstObject];
    XCTAssertEqual([diagram kind], OMRenderedObjectKindDiagram);
    XCTAssertTrue([[diagram source] hasPrefix:@"flowchart LR"]);
    XCTAssertEqual([[renderer diagramBlocks] count], (NSUInteger)1);
}

- (void)testUnsupportedMermaidTypeShowsSourceWithNotice
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```mermaid\n"
                          "sequenceDiagram\n"
                          "    Alice->>Bob: Hi\n"
                          "```\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"Alice->>Bob: Hi"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"mermaid sequenceDiagram: this diagram type isn't drawn yet"].location != NSNotFound);
    XCTAssertNil([self firstAttachmentInRenderedString:rendered]);
}

- (void)testBrokenFlowchartShowsSourceWithDiagnostic
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"Intro\n\n```mermaid\n"
                          "flowchart TD\n"
                          "    A --> \n"
                          "```\n";
    NSString *text = [[renderer attributedStringFromMarkdown:markdown] string];
    XCTAssertTrue([text rangeOfString:@"mermaid flowchart: line 5:"].location != NSNotFound, @"%@", text);
}

- (void)testMermaidDiagnosticIsNotPartOfAnyCodeBlockRange
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```mermaid\n"
                          "erDiagram\n"
                          "    A {\n"
                          "        lonely\n"
                          "    }\n"
                          "```\n";

    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSRange diagnosticRange = [[rendered string] rangeOfString:@"mermaid erDiagram, line 4:"];
    XCTAssertTrue(diagnosticRange.location != NSNotFound);

    for (NSValue *value in [renderer codeBlockRanges]) {
        NSRange codeRange = [value rangeValue];
        XCTAssertTrue(NSIntersectionRange(codeRange, diagnosticRange).length == 0,
                      @"diagnostic must sit outside the code-block background range");
    }
}

- (void)testDrawnDiagramIsExposedWithItsSourceForCopying
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];

    NSArray *blocks = [renderer diagramBlocks];
    XCTAssertEqual([blocks count], (NSUInteger)1);

    NSDictionary *block = [blocks objectAtIndex:0];
    NSRange range = [[block objectForKey:OMMarkdownRendererDiagramRangeKey] rangeValue];
    XCTAssertEqual(range.length, (NSUInteger)1, @"a drawn diagram is one attachment character");
    XCTAssertTrue(NSMaxRange(range) <= [rendered length]);
    XCTAssertEqual([[rendered string] characterAtIndex:range.location], (unichar)NSAttachmentCharacter);

    NSString *source = [block objectForKey:OMMarkdownRendererDiagramSourceKey];
    XCTAssertTrue([source rangeOfString:@"CUSTOMER ||--o{ ORDER : places"].location != NSNotFound,
                  @"the copy button needs the original mermaid source");
}

- (void)testSourceCodeDiagramPolicyRendersTheFenceAsCode
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    XCTAssertEqual([options diagramRenderingPolicy], OMMarkdownDiagramRenderingPolicyNative,
                   @"drawing is the default");
    [options setDiagramRenderingPolicy:OMMarkdownDiagramRenderingPolicySourceCode];

    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                              parsingOptions:options] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];

    XCTAssertNil([self firstAttachmentInRenderedString:rendered]);
    XCTAssertEqual([[renderer diagramBlocks] count], (NSUInteger)0);
    XCTAssertTrue([[rendered string] rangeOfString:@"CUSTOMER ||--o{ ORDER"].location != NSNotFound);
    XCTAssertTrue([[renderer codeBlockRanges] count] > 0);
}

- (void)testSourceCodeDiagramPolicyStaysSilentOnMalformedDiagrams
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setDiagramRenderingPolicy:OMMarkdownDiagramRenderingPolicySourceCode];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                              parsingOptions:options] autorelease];

    NSString *markdown = @"```mermaid\nerDiagram\n    A {\n        lonely\n    }\n```\n";
    NSString *text = [[renderer attributedStringFromMarkdown:markdown] string];
    XCTAssertTrue([text rangeOfString:@"mermaid erDiagram"].location == NSNotFound,
                  @"asking for source should not also produce diagnostics");
}

- (void)testDiagramPolicySurvivesParsingOptionsCopy
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setDiagramRenderingPolicy:OMMarkdownDiagramRenderingPolicySourceCode];
    OMMarkdownParsingOptions *copy = [[options copy] autorelease];
    XCTAssertEqual([copy diagramRenderingPolicy], OMMarkdownDiagramRenderingPolicySourceCode);
}

- (void)testDiagramBlocksAreClearedWhenARenderHasNoDiagram
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer attributedStringFromMarkdown:[self sampleMermaidMarkdown]];
    XCTAssertEqual([[renderer diagramBlocks] count], (NSUInteger)1);

    [renderer attributedStringFromMarkdown:@"# Just a heading\n"];
    XCTAssertEqual([[renderer diagramBlocks] count], (NSUInteger)0,
                   @"stale diagram ranges would misplace copy buttons");
}

- (NSArray *)renderedObjectsInString:(NSAttributedString *)rendered
{
    NSMutableArray *objects = [NSMutableArray array];
    NSString *text = [rendered string];
    NSUInteger index = 0;
    for (; index < [text length]; index++) {
        OMRenderedObject *object = [rendered attribute:OMRenderedObjectAttributeName atIndex:index effectiveRange:NULL];
        if (object != nil) {
            XCTAssertEqual([text characterAtIndex:index], (unichar)NSAttachmentCharacter);
            [objects addObject:object];
        }
    }
    return objects;
}

- (void)testPipeTableCarriesItsMarkdownAsRenderedObject
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"Intro\n\n| a | b |\n|---|---|\n| 1 | 2 |\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    XCTAssertEqual([[self renderedObjectsInString:rendered] count], (NSUInteger)0, @"text, not an attachment");
    OMRenderedObject *table = [[self textTableInRenderedString:rendered range:NULL] renderedObject];
    XCTAssertNotNil(table);
    XCTAssertEqual([table kind], OMRenderedObjectKindTable);
    XCTAssertEqualObjects([table source], @"| a | b |\n|---|---|\n| 1 | 2 |");
    XCTAssertEqualObjects([table markdown], [table source]);
    XCTAssertEqual([table sourceLineRange].location, (NSUInteger)3);
    XCTAssertEqual([table sourceLineRange].length, (NSUInteger)3);
    XCTAssertEqual([table sourceRange].location, [markdown rangeOfString:@"| a |"].location);
}

- (void)testWideTableAllowedToOverflowStaysAnObject
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setAllowTableHorizontalOverflow:YES];
    NSArray *objects = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:@"| a | b |\n|---|---|\n| 1 | 2 |\n"]];
    XCTAssertEqual([objects count], (NSUInteger)1);
    OMRenderedObject *table = [objects firstObject];
    XCTAssertEqual([table kind], OMRenderedObjectKindTable);
}

- (void)testMermaidDiagramCarriesItsSourceAsRenderedObject
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"# Model\n\n```mermaid\nerDiagram\n    CUSTOMER ||--o{ ORDER : places\n```\n";
    NSArray *objects = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)1);
    OMRenderedObject *diagram = [objects firstObject];
    XCTAssertEqual([diagram kind], OMRenderedObjectKindDiagram);
    XCTAssertEqualObjects([diagram source], @"erDiagram\n    CUSTOMER ||--o{ ORDER : places\n");
    XCTAssertEqualObjects([diagram markdown], @"```mermaid\nerDiagram\n    CUSTOMER ||--o{ ORDER : places\n```");
    XCTAssertEqual([diagram sourceLineRange].location, (NSUInteger)3);
    XCTAssertEqual([diagram sourceLineRange].length, (NSUInteger)4);
}

- (void)testImageCarriesItsMarkdownAsRenderedObject
{
    NSString *path = [self writeTemporaryImage];
    NSString *markdown = [NSString stringWithFormat:@"Text\n\nSee ![a *small* icon](%@ \"Icon\") here.", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSArray *objects = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)1);
    OMRenderedObject *image = [objects firstObject];
    XCTAssertEqual([image kind], OMRenderedObjectKindImage);
    NSString *expected = [NSString stringWithFormat:@"![a small icon](%@ \"Icon\")", path];
    XCTAssertEqualObjects([image source], expected);
    XCTAssertEqual([image sourceLineRange].location, (NSUInteger)3);
    [self removeFileIfPresent:path];
}

- (void)testImagesFindTheirInnermostBlockAmongManyAnchors
{
    // Objects resolve against an index of the block anchors (#94): each
    // takes the lines of the innermost block around it, also inside a
    // quote's list, and also far down a long document.
    NSString *path = [self writeTemporaryImage];
    NSMutableString *markdown = [NSMutableString string];
    NSUInteger index = 0;
    for (; index < 60; index++) {
        [markdown appendFormat:@"## Heading %lu\n\n![i](%@)\n\n", (unsigned long)index, path];
    }
    [markdown appendFormat:@"> Quote\n>\n> - one\n> - two ![j](%@)\n>   more\n", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSArray *objects = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)61);
    if ([objects count] != 61) {
        [self removeFileIfPresent:path];
        return;
    }
    for (index = 0; index < 60; index++) {
        NSRange lines = [[objects objectAtIndex:index] sourceLineRange];
        XCTAssertEqual(lines.location, (NSUInteger)(3 + 4 * index));
        XCTAssertEqual(lines.length, (NSUInteger)1);
    }
    NSRange nested = [[objects lastObject] sourceLineRange];
    XCTAssertEqual(nested.location, (NSUInteger)244);
    XCTAssertEqual(nested.length, (NSUInteger)2);
    [self removeFileIfPresent:path];
}

- (void)testMathCarriesItsLaTeXAsRenderedObject
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSString *markdown = @"Inline $a^2$ here.\n\n$$\n\\frac{1}{2}\n$$\n";
    NSArray *objects = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)2);
    if ([objects count] != 2) {
        return;
    }
    OMRenderedObject *inlineMath = [objects objectAtIndex:0];
    XCTAssertEqual([inlineMath kind], OMRenderedObjectKindInlineMath);
    XCTAssertEqualObjects([inlineMath source], @"a^2");
    XCTAssertEqualObjects([inlineMath markdown], @"$a^2$");
    XCTAssertEqual([inlineMath sourceLineRange].location, (NSUInteger)1);
    OMRenderedObject *displayMath = [objects objectAtIndex:1];
    XCTAssertEqual([displayMath kind], OMRenderedObjectKindDisplayMath);
    XCTAssertTrue([[displayMath source] rangeOfString:@"\\frac{1}{2}"].location != NSNotFound);
    XCTAssertEqualObjects([displayMath markdown], @"$$\n\\frac{1}{2}\n$$");
    XCTAssertEqual([displayMath sourceLineRange].location, (NSUInteger)3);
    XCTAssertEqual([displayMath sourceLineRange].length, (NSUInteger)3);
}

- (void)testCachedMathAttachmentsDoNotShareObjectsAcrossRenders
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSArray *first = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:@"$x$"]];
    NSArray *second = [self renderedObjectsInString:[renderer attributedStringFromMarkdown:@"Line\n\n$x$"]];
    XCTAssertEqual([first count], (NSUInteger)1);
    XCTAssertEqual([second count], (NSUInteger)1);
    XCTAssertEqual([[first firstObject] sourceLineRange].location, (NSUInteger)1);
    XCTAssertEqual([[second firstObject] sourceLineRange].location, (NSUInteger)3);
}

- (NSString *)sourceTextOfObject:(OMRenderedObject *)object inMarkdown:(NSString *)markdown
{
    NSRange range = [object sourceRange];
    if (range.location == NSNotFound || NSMaxRange(range) > [markdown length]) {
        return nil;
    }
    return [markdown substringWithRange:range];
}

- (OMMarkdownRenderer *)externalMathRenderer
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    return [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];
}

- (void)testInlineMathSourceRangeHandlesEscapesAndRepeats
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    NSString *markdown = @"Intro\n\nArea $x^2\\,dx$ then $a$ and $a$ again.\n";
    NSArray *objects = [self renderedObjectsInString:[[self externalMathRenderer] attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)3);
    if ([objects count] != 3) {
        return;
    }
    XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:0] inMarkdown:markdown], @"$x^2\\,dx$");
    NSRange first = [[objects objectAtIndex:1] sourceRange];
    NSRange second = [[objects objectAtIndex:2] sourceRange];
    XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:1] inMarkdown:markdown], @"$a$");
    XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:2] inMarkdown:markdown], @"$a$");
    XCTAssertTrue(second.location > first.location);
}

- (void)testDisplayMathSourceRangeCoversItsFence
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    NSString *markdown = @"Text\n\n$$\n\\frac{1}{2}\n$$\n\nMore";
    NSArray *objects = [self renderedObjectsInString:[[self externalMathRenderer] attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)1);
    XCTAssertEqualObjects([self sourceTextOfObject:[objects firstObject] inMarkdown:markdown], @"$$\n\\frac{1}{2}\n$$");
}

- (void)testMathCacheInvalidationStillRendersFormula
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    OMMarkdownRenderer *renderer = [self externalMathRenderer];
    NSTextAttachment *first = [self firstAttachmentInRenderedString:[renderer attributedStringFromMarkdown:@"$q^3$"]];
    NSTextAttachment *cached = [self firstAttachmentInRenderedString:[renderer attributedStringFromMarkdown:@"$q^3$"]];
    XCTAssertNotNil(first);
    XCTAssertTrue(first == cached, @"an unchanged formula should come from the cache");
    [OMMarkdownRenderer invalidateCachedMathForFormula:@"q^3"];
    NSTextAttachment *fresh = [self firstAttachmentInRenderedString:[renderer attributedStringFromMarkdown:@"$q^3$"]];
    XCTAssertNotNil(fresh);
    XCTAssertTrue(fresh != first, @"invalidation should force a new render");
}

- (void)testImageAndTableSourceRanges
{
    NSString *path = [self writeTemporaryImage];
    NSString *markdown = [NSString stringWithFormat:@"See ![one](%@) and ![two](%@ \"T\").\n\n| a | b |\n|---|---|\n| 1 | 2 |\n", path, path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSMutableArray *objects = [NSMutableArray arrayWithArray:[self renderedObjectsInString:rendered]];
    OMRenderedObject *table = [[self textTableInRenderedString:rendered range:NULL] renderedObject];
    if (table != nil) {
        [objects addObject:table];
    }
    XCTAssertEqual([objects count], (NSUInteger)3);
    if ([objects count] == 3) {
        XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:0] inMarkdown:markdown],
                              ([NSString stringWithFormat:@"![one](%@)", path]));
        XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:1] inMarkdown:markdown],
                              ([NSString stringWithFormat:@"![two](%@ \"T\")", path]));
        XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:2] inMarkdown:markdown],
                              @"| a | b |\n|---|---|\n| 1 | 2 |");
    }
    [self removeFileIfPresent:path];
}

- (void)testInlineMathKeepsBackslashEscapesFromSource
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    NSString *markdown = @"# Heading $p\\;q$\n\nArea $x^2\\,dx$, set $\\{a, b\\}$ and `$c\\,d$` code.\n\nInline display $$u\\!v$$ here.\n";
    NSArray *objects = [self renderedObjectsInString:[[self externalMathRenderer] attributedStringFromMarkdown:markdown]];
    XCTAssertEqual([objects count], (NSUInteger)4);
    if ([objects count] != 4) {
        return;
    }
    XCTAssertEqualObjects([[objects objectAtIndex:0] source], @"p\\;q");
    XCTAssertEqualObjects([[objects objectAtIndex:1] source], @"x^2\\,dx");
    XCTAssertEqualObjects([[objects objectAtIndex:1] markdown], @"$x^2\\,dx$");
    XCTAssertEqualObjects([[objects objectAtIndex:2] source], @"\\{a, b\\}");
    XCTAssertEqual([(OMRenderedObject *)[objects objectAtIndex:3] kind], OMRenderedObjectKindDisplayMath);
    XCTAssertEqualObjects([[objects objectAtIndex:3] source], @"u\\!v");
    XCTAssertEqualObjects([self sourceTextOfObject:[objects objectAtIndex:2] inMarkdown:markdown], @"$\\{a, b\\}$");
}

- (void)testInlineMathWithEntityFallsBackToParsedText
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    NSArray *objects = [self renderedObjectsInString:[[self externalMathRenderer] attributedStringFromMarkdown:@"Compare $a &lt; b$ now."]];
    XCTAssertEqual([objects count], (NSUInteger)1);
    XCTAssertEqualObjects([[objects firstObject] source], @"a < b");
}

// Rows of the first table's cells, read from its drawing cell.
// The first text table's cells, wrapped lines joined, by row.
- (NSArray *)tableRowsInRenderedString:(NSAttributedString *)rendered
{
    NSRange tableRange;
    if ([self textTableInRenderedString:rendered range:&tableRange] == nil) {
        return nil;
    }
    NSMutableArray *rows = [NSMutableArray array];
    NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger index = tableRange.location;
    while (index < NSMaxRange(tableRange)) {
        NSRange rowRange;
        [rendered attribute:OMTextTableRowAttributeName atIndex:index longestEffectiveRange:&rowRange inRange:tableRange];
        index = NSMaxRange(rowRange);
        NSMutableArray *cells = [NSMutableArray array];
        NSArray *lines = [[[rendered string] substringWithRange:rowRange] componentsSeparatedByString:@"\n"];
        for (NSString *line in lines) {
            if ([line length] == 0) {
                continue;
            }
            NSArray *parts = [line componentsSeparatedByString:@"\t"];
            NSUInteger column = 0;
            for (; column < [parts count]; column++) {
                NSString *part = [[parts objectAtIndex:column] stringByTrimmingCharactersInSet:space];
                if (column >= [cells count]) {
                    [cells addObject:part];
                } else if ([part length] > 0) {
                    NSString *before = [cells objectAtIndex:column];
                    [cells replaceObjectAtIndex:column withObject:([before length] > 0
                        ? [NSString stringWithFormat:@"%@ %@", before, part] : part)];
                }
            }
        }
        [rows addObject:cells];
    }
    return rows;
}

- (void)testTaskListItemsRenderCheckboxes
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *text = [[renderer attributedStringFromMarkdown:@"- [ ] open task\n- [x] done task\n- plain item\n"] string];
    XCTAssertTrue([text rangeOfString:@"☐ open task"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"☑ done task"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"\u2022 plain item"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"[x]"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"[ ]"].location == NSNotFound);
}

// The indexes of the boxes that carry the task item attribute, in order.
- (NSArray *)taskBoxIndexesIn:(NSAttributedString *)rendered
{
    NSMutableArray *indexes = [NSMutableArray array];
    NSUInteger index = 0;
    while (index < [rendered length]) {
        NSRange run = NSMakeRange(0, 0);
        id value = [rendered attribute:OMMarkdownRendererTaskItemAttributeName
                               atIndex:index
                 longestEffectiveRange:&run
                               inRange:NSMakeRange(index, [rendered length] - index)];
        if (value != nil) {
            NSUInteger at = 0;
            for (at = run.location; at < NSMaxRange(run); at++) {
                [indexes addObject:[NSNumber numberWithUnsignedInteger:at]];
            }
        }
        index = NSMaxRange(run) > index ? NSMaxRange(run) : index + 1;
    }
    return indexes;
}

// Each item points at its own brackets in markdown, agrees with its box, and
// the boxes and items pair up one to one.
- (void)assertTaskItems:(NSArray *)items
               rendered:(NSAttributedString *)rendered
               markdown:(NSString *)markdown
{
    NSArray *boxes = [self taskBoxIndexesIn:rendered];
    NSMutableSet *locations = [NSMutableSet set];
    NSUInteger i = 0;
    XCTAssertEqual([boxes count], [items count]);
    for (i = 0; i < [items count] && i < [boxes count]; i++) {
        NSDictionary *item = [items objectAtIndex:i];
        NSUInteger location = [[item objectForKey:OMMarkdownRendererTaskItemSourceLocationKey] unsignedIntegerValue];
        BOOL checked = [[item objectForKey:OMMarkdownRendererTaskItemCheckedKey] boolValue];
        unichar box = [[rendered string] characterAtIndex:[[boxes objectAtIndex:i] unsignedIntegerValue]];
        XCTAssertTrue(location >= 1 && location + 1 < [markdown length]);
        XCTAssertEqual([markdown characterAtIndex:location - 1], (unichar)'[');
        XCTAssertEqual([markdown characterAtIndex:location + 1], (unichar)']');
        unichar state = [markdown characterAtIndex:location];
        XCTAssertEqual((state == 'x' || state == 'X'), checked);
        XCTAssertEqual(box, (unichar)(checked ? 0x2611 : 0x2610));
        [locations addObject:[NSNumber numberWithUnsignedInteger:location]];
    }
    XCTAssertEqual([locations count], [items count]);
}

// Toggles item n in markdown at its reported location.
- (NSString *)markdown:(NSString *)markdown togglingTaskItem:(NSDictionary *)item
{
    NSUInteger location = [[item objectForKey:OMMarkdownRendererTaskItemSourceLocationKey] unsignedIntegerValue];
    BOOL checked = [[item objectForKey:OMMarkdownRendererTaskItemCheckedKey] boolValue];
    return [markdown stringByReplacingCharactersInRange:NSMakeRange(location, 1)
                                             withString:(checked ? @" " : @"x")];
}

// Each box maps back to its own "[ ]": identical items, nested and ordered
// items. A "[ ]" in code, in text or in a quote is no item (cmark-gfm
// finds no task items in block quotes).
- (void)testTaskItemsMapToTheirOwnBrackets
{
    NSString *markdown = @"# Tasks\n"
                         @"\n"
                         @"- [ ] same\n"
                         @"- [ ] same\n"
                         @"  - [x] nested\n"
                         @"    - [ ] deeper\n"
                         @"\n"
                         @"1. [X] ordered\n"
                         @"10) [ ] ten\n"
                         @"\n"
                         @"> - [ ] quoted\n"
                         @"\n"
                         @"```\n"
                         @"- [ ] in code\n"
                         @"```\n"
                         @"\n"
                         @"    - [ ] indented code\n"
                         @"\n"
                         @"- plain [ ] text\n"
                         @"- [ ]\n";
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSArray *items = [renderer taskItems];
    NSUInteger i = 0;

    XCTAssertEqual([items count], (NSUInteger)6);
    [self assertTaskItems:items rendered:rendered markdown:markdown];
    NSInteger lines[6] = { 3, 4, 5, 6, 8, 9 };
    for (i = 0; i < [items count] && i < 6; i++) {
        XCTAssertEqual([[[items objectAtIndex:i] objectForKey:OMMarkdownRendererTaskItemSourceLineKey] integerValue], lines[i]);
    }

    // Toggling the second "same" changes that item and no other.
    NSString *toggled = [self markdown:markdown togglingTaskItem:[items objectAtIndex:1]];
    [renderer attributedStringFromMarkdown:toggled];
    NSArray *after = [renderer taskItems];
    XCTAssertEqual([after count], [items count]);
    for (i = 0; i < [after count] && i < [items count]; i++) {
        BOOL before = [[[items objectAtIndex:i] objectForKey:OMMarkdownRendererTaskItemCheckedKey] boolValue];
        BOOL now = [[[after objectAtIndex:i] objectForKey:OMMarkdownRendererTaskItemCheckedKey] boolValue];
        XCTAssertEqual(now, (i == 1 ? !before : before));
    }
    XCTAssertTrue([toggled rangeOfString:@"- [ ] in code"].location != NSNotFound);
    XCTAssertTrue([[rendered string] rangeOfString:@"[ ] quoted"].location != NSNotFound);
}

// Locations are UTF-16 indexes into the markdown as given: CRLF line ends, a
// tab after the marker, text beyond the BMP before the list, front matter.
- (void)testTaskItemLocationsWithCRLFTabsUnicodeAndFrontMatter
{
    NSString *markdown = @"---\r\n"
                         @"title: été\r\n"
                         @"---\r\n"
                         @"Intro é \U0001F389 café\r\n"
                         @"\r\n"
                         @"-\t[ ] tab\r\n"
                         @"- [x] crlf \U0001F389\r\n"
                         @"\r\n"
                         @"* [ ] star \u00e9\r\n"
                         @"  + [X] plus\r\n";
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSArray *items = [renderer taskItems];

    XCTAssertEqual([items count], (NSUInteger)4);
    [self assertTaskItems:items rendered:rendered markdown:markdown];
    NSString *toggled = markdown;
    for (NSDictionary *item in items) {
        toggled = [self markdown:toggled togglingTaskItem:item];
    }
    XCTAssertTrue([toggled rangeOfString:@"-\t[x] tab\r\n"].location != NSNotFound);
    XCTAssertTrue([toggled rangeOfString:@"- [ ] crlf"].location != NSNotFound);
    XCTAssertTrue([toggled rangeOfString:@"* [x] star"].location != NSNotFound);
    XCTAssertTrue([toggled rangeOfString:@"  + [ ] plus"].location != NSNotFound);
}

// The pointing hand is only on boxes a view lets you click; a later render
// without task items leaves none from the earlier one.
- (void)testTaskBoxCursorOnlyWhenInteractiveAndItemsResetEachRender
{
    NSString *markdown = @"- [ ] one\n- [x] two\n";
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSUInteger box = [[[self taskBoxIndexesIn:rendered] objectAtIndex:0] unsignedIntegerValue];
    XCTAssertNil([rendered attribute:NSCursorAttributeName atIndex:box effectiveRange:NULL]);

    [renderer setInteractiveTaskItems:YES];
    rendered = [renderer attributedStringFromMarkdown:markdown];
    box = [[[self taskBoxIndexesIn:rendered] objectAtIndex:0] unsignedIntegerValue];
    XCTAssertEqualObjects([rendered attribute:NSCursorAttributeName atIndex:box effectiveRange:NULL],
                          [NSCursor pointingHandCursor]);
    XCTAssertNil([rendered attribute:NSCursorAttributeName atIndex:box + 1 effectiveRange:NULL]);

    [renderer attributedStringFromMarkdown:@"No tasks here.\n"];
    XCTAssertEqual([[renderer taskItems] count], (NSUInteger)0);
}

- (void)testFootnotesRenderAsSuperscriptAndNumberedNotes
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Claim[^src] and more[^two].\n\n[^two]: Second note.\n[^src]: First note.\n"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"[^"].location == NSNotFound);
    NSRange reference = [text rangeOfString:@"Claim1"];
    XCTAssertTrue(reference.location != NSNotFound);
    if (reference.location != NSNotFound) {
        NSNumber *superscript = [rendered attribute:NSSuperscriptAttributeName atIndex:NSMaxRange(reference) - 1 effectiveRange:NULL];
        XCTAssertEqual([superscript intValue], 1);
    }
    NSRange first = [text rangeOfString:@"1. First note."];
    NSRange second = [text rangeOfString:@"2. Second note."];
    XCTAssertTrue(first.location != NSNotFound);
    XCTAssertTrue(second.location != NSNotFound);
    XCTAssertTrue(first.location < second.location);
}

// The range carrying a footnote anchor, or {NSNotFound, 0}.
static NSRange OMFootnoteAnchorRange(NSAttributedString *rendered, NSString *anchor)
{
    NSUInteger index = 0;
    while (index < [rendered length]) {
        NSRange effective = NSMakeRange(index, 1);
        id value = [rendered attribute:OMMarkdownRendererFootnoteAnchorAttributeName
                               atIndex:index
                        effectiveRange:&effective];
        if ([value isEqual:anchor]) {
            return effective;
        }
        index = NSMaxRange(effective);
    }
    return NSMakeRange(NSNotFound, 0);
}

- (void)testFootnoteReferencesLinkToNotesAndNotesLinkBack
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"One[^note] and again[^note].\n\nCode[^code].\n\n[^note]: The note.\n\n[^code]:\n        code only\n"];
    NSString *text = [rendered string];

    // Each reference links to its note and carries its own anchor.
    NSRange first = OMFootnoteAnchorRange(rendered, @"fnref-note");
    NSRange second = OMFootnoteAnchorRange(rendered, @"fnref-note-2");
    XCTAssertTrue(first.location != NSNotFound);
    XCTAssertTrue(second.location != NSNotFound);
    if (first.location == NSNotFound || second.location == NSNotFound) {
        return;
    }
    XCTAssertTrue(first.location < second.location);
    NSURL *toNote = [rendered attribute:NSLinkAttributeName atIndex:first.location effectiveRange:NULL];
    XCTAssertNil([toNote scheme]);
    XCTAssertEqualObjects([toNote fragment], @"fn-note");

    // The note is anchored and links back to both references.
    NSRange note = OMFootnoteAnchorRange(rendered, @"fn-note");
    XCTAssertTrue(note.location != NSNotFound && note.location > second.location);
    NSRange noteText = [text rangeOfString:@"The note. \u21A9 \u21A92"];
    XCTAssertTrue(noteText.location != NSNotFound);
    if (noteText.location != NSNotFound) {
        NSUInteger backIndex = NSMaxRange(noteText) - 4;
        NSUInteger secondBackIndex = NSMaxRange(noteText) - 2;
        NSURL *back = [rendered attribute:NSLinkAttributeName atIndex:backIndex effectiveRange:NULL];
        NSURL *secondBack = [rendered attribute:NSLinkAttributeName atIndex:secondBackIndex effectiveRange:NULL];
        XCTAssertEqualObjects([back fragment], @"fnref-note");
        XCTAssertEqualObjects([secondBack fragment], @"fnref-note-2");
    }

    // A note ending in a code block gets its link back in a paragraph of its own.
    NSRange codeNote = OMFootnoteAnchorRange(rendered, @"fn-code");
    XCTAssertTrue(codeNote.location != NSNotFound);
    NSRange codeText = [text rangeOfString:@"code only"];
    XCTAssertTrue(codeText.location != NSNotFound);
    if (codeText.location != NSNotFound) {
        NSRange arrow = [text rangeOfString:@"\u21A9" options:0 range:NSMakeRange(NSMaxRange(codeText), [text length] - NSMaxRange(codeText))];
        XCTAssertTrue(arrow.location != NSNotFound);
        if (arrow.location != NSNotFound) {
            NSURL *back = [rendered attribute:NSLinkAttributeName atIndex:arrow.location effectiveRange:NULL];
            XCTAssertEqualObjects([back fragment], @"fnref-code");
        }
    }
}

- (void)testBareURLsBecomeLinks
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Visit https://commonmark.org/help or www.example.com today."];
    NSString *text = [rendered string];
    NSRange url = [text rangeOfString:@"https://commonmark.org/help"];
    NSRange www = [text rangeOfString:@"www.example.com"];
    XCTAssertTrue(url.location != NSNotFound && www.location != NSNotFound);
    if (url.location != NSNotFound && www.location != NSNotFound) {
        id link = [rendered attribute:NSLinkAttributeName atIndex:url.location effectiveRange:NULL];
        XCTAssertTrue([[link description] hasPrefix:@"https://commonmark.org/help"]);
        id wwwLink = [rendered attribute:NSLinkAttributeName atIndex:www.location effectiveRange:NULL];
        XCTAssertTrue([[wwwLink description] rangeOfString:@"www.example.com"].location != NSNotFound);
    }
}

- (void)testSingleTildeStrikethroughFollowsGFM
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Keep ~gone~ text."];
    XCTAssertTrue([[rendered string] rangeOfString:@"Keep gone text."].location != NSNotFound);
    XCTAssertTrue([self isStruckText:@"gone" inRenderedString:rendered]);
}

- (void)testTablesRenderInsideQuotesListsAndAfterParagraphs
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSArray *documents = [NSArray arrayWithObjects:
                          @"> | a | b |\n> |---|---|\n> | 1 | 2 |\n",
                          @"- item\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |\n",
                          @"Intro line\n| a | b |\n|---|---|\n| 1 | 2 |\n",
                          nil];
    for (NSString *markdown in documents) {
        NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
        XCTAssertNotNil([self textTableInRenderedString:rendered range:NULL], @"%@", markdown);
        NSArray *rows = [self tableRowsInRenderedString:rendered];
        XCTAssertEqualObjects(rows, ([NSArray arrayWithObjects:
                                      [NSArray arrayWithObjects:@"a", @"b", nil],
                                      [NSArray arrayWithObjects:@"1", @"2", nil], nil]), @"%@", markdown);
    }
}

- (void)testTableCellsKeepFormattingEscapesAndUnicode
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"| Name | Note |\n|:--|--:|\n| **bold** | a \\| b |\n| café über | 3 | extra |\n| short |\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSArray *rows = [self tableRowsInRenderedString:rendered];
    XCTAssertEqual([rows count], (NSUInteger)4);
    if ([rows count] == 4) {
        XCTAssertEqualObjects([rows objectAtIndex:1], ([NSArray arrayWithObjects:@"bold", @"a | b", nil]));
        XCTAssertEqualObjects([rows objectAtIndex:2], ([NSArray arrayWithObjects:@"café über", @"3", nil]));
        XCTAssertEqualObjects([rows objectAtIndex:3], ([NSArray arrayWithObjects:@"short", @"", nil]));
    }
    NSRange bold = [[rendered string] rangeOfString:@"bold"];
    NSFont *font = [rendered attribute:NSFontAttributeName atIndex:bold.location effectiveRange:NULL];
    XCTAssertTrue(([[NSFontManager sharedFontManager] traitsOfFont:font] & NSBoldFontMask) != 0);
}

- (void)testHeadingAnchorsFollowGitHubSlugRules
{
    XCTAssertEqualObjects([OMMarkdownRenderer anchorSlugForHeadingTitle:@"Hello, World!"], @"hello-world");
    XCTAssertEqualObjects([OMMarkdownRenderer anchorSlugForHeadingTitle:@"foo-bar_baz 2.0"], @"foo-bar_baz-20");
    XCTAssertEqualObjects([OMMarkdownRenderer anchorSlugForHeadingTitle:@"Über Café"], @"über-café");
    XCTAssertEqualObjects([OMMarkdownRenderer anchorSlugForHeadingTitle:@"a  b"], @"a--b");
    XCTAssertEqualObjects([OMMarkdownRenderer anchorSlugForHeadingTitle:@"C++ & Objective-C"], @"c--objective-c");
}

- (void)testHeadingsListDeduplicatesAnchorsAndRecordsRanges
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"# Repeat\n\ntext\n\n## Repeat-1\n\n### Repeat\n\nSetext `Code` *em*\n---------\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSArray *headings = [renderer headings];
    XCTAssertEqual([headings count], (NSUInteger)4);
    if ([headings count] != 4) {
        return;
    }
    NSArray *expectedAnchors = [NSArray arrayWithObjects:@"repeat", @"repeat-1", @"repeat-2", @"setext-code-em", nil];
    NSArray *expectedLevels = [NSArray arrayWithObjects:@1, @2, @3, @2, nil];
    NSArray *expectedLines = [NSArray arrayWithObjects:@1, @5, @7, @9, nil];
    NSUInteger index = 0;
    for (; index < 4; index++) {
        NSDictionary *heading = [headings objectAtIndex:index];
        XCTAssertEqualObjects([heading objectForKey:OMMarkdownRendererHeadingAnchorKey], [expectedAnchors objectAtIndex:index]);
        XCTAssertEqualObjects([heading objectForKey:OMMarkdownRendererHeadingLevelKey], [expectedLevels objectAtIndex:index]);
        XCTAssertEqualObjects([heading objectForKey:OMMarkdownRendererHeadingSourceLineKey], [expectedLines objectAtIndex:index]);
        NSRange range = [[heading objectForKey:OMMarkdownRendererHeadingRangeKey] rangeValue];
        XCTAssertEqualObjects([[rendered string] substringWithRange:range], [heading objectForKey:OMMarkdownRendererHeadingTitleKey]);
        XCTAssertEqualObjects([rendered attribute:OMMarkdownRendererHeadingAnchorAttributeName atIndex:range.location effectiveRange:NULL],
                              [expectedAnchors objectAtIndex:index]);
    }
    XCTAssertEqualObjects([[headings lastObject] objectForKey:OMMarkdownRendererHeadingTitleKey], @"Setext Code em");
}

- (void)testFragmentLinksStayInTheDocument
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setBaseURL:[NSURL fileURLWithPath:@"/tmp/objcmarkdown-frag/" isDirectory:YES]];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"See [setup](#setup), [café](#café-notes) and [other](other.md#usage).\n\n## Setup\n"];
    NSString *text = [rendered string];

    NSURL *setup = [rendered attribute:NSLinkAttributeName atIndex:[text rangeOfString:@"setup"].location effectiveRange:NULL];
    XCTAssertTrue([setup isKindOfClass:[NSURL class]]);
    XCTAssertNil([setup scheme]);
    XCTAssertEqualObjects([setup fragment], @"setup");
    XCTAssertEqual([[setup path] length], (NSUInteger)0);

    NSURL *cafe = [rendered attribute:NSLinkAttributeName atIndex:[text rangeOfString:@"café"].location effectiveRange:NULL];
    XCTAssertEqualObjects([[cafe fragment] stringByRemovingPercentEncoding], @"café-notes");

    NSURL *other = [rendered attribute:NSLinkAttributeName atIndex:[text rangeOfString:@"other"].location effectiveRange:NULL];
    XCTAssertTrue([other isFileURL]);
    XCTAssertEqualObjects([[other path] lastPathComponent], @"other.md");
    XCTAssertEqualObjects([other fragment], @"usage");
}

- (NSParagraphStyle *)paragraphStyleAtText:(NSString *)needle inRenderedString:(NSAttributedString *)rendered
{
    NSRange range = [[rendered string] rangeOfString:needle];
    if (range.location == NSNotFound) {
        return nil;
    }
    return [rendered attribute:NSParagraphStyleAttributeName atIndex:range.location effectiveRange:NULL];
}

- (void)testBlocksInsideListItemsAlignWithTheItemText
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"- first line  \n  after break\n\n  second paragraph\n\n  ```\n  code line\n  ```\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |\n\nOutside paragraph\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];

    NSParagraphStyle *first = [self paragraphStyleAtText:@"first line" inRenderedString:rendered];
    CGFloat contentIndent = [first headIndent];
    XCTAssertTrue(contentIndent > [first firstLineHeadIndent], @"the bullet hangs left of the item text");

    NSParagraphStyle *afterBreak = [self paragraphStyleAtText:@"after break" inRenderedString:rendered];
    NSParagraphStyle *second = [self paragraphStyleAtText:@"second paragraph" inRenderedString:rendered];
    NSParagraphStyle *code = [self paragraphStyleAtText:@"code line" inRenderedString:rendered];
    XCTAssertEqualWithAccuracy([afterBreak firstLineHeadIndent], contentIndent, 0.5);
    XCTAssertEqualWithAccuracy([second firstLineHeadIndent], contentIndent, 0.5);
    XCTAssertEqualWithAccuracy([second headIndent], contentIndent, 0.5);
    XCTAssertTrue([code firstLineHeadIndent] > contentIndent, @"code sits inside the item, past its text edge");

    OMTextTable *table = [self textTableInRenderedString:rendered range:NULL];
    XCTAssertNotNil(table);
    XCTAssertEqualWithAccuracy([[[table columnEdges] firstObject] doubleValue], floor(contentIndent), 0.5,
                               @"the table's left edge lines up with the item text");

    NSParagraphStyle *outside = [self paragraphStyleAtText:@"Outside paragraph" inRenderedString:rendered];
    XCTAssertEqualWithAccuracy([outside firstLineHeadIndent], 0.0, 0.5);
}

- (void)testMermaidDiagramIsCentredAndFollowedByABlankLine
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = @"```mermaid\nerDiagram\n    A ||--o{ B : has\n```\n```\nnext block\n```\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    unichar attachmentCharacter = NSAttachmentCharacter;
    NSRange diagram = [text rangeOfString:[NSString stringWithCharacters:&attachmentCharacter length:1]];
    XCTAssertTrue(diagram.location != NSNotFound);
    if (diagram.location == NSNotFound) {
        return;
    }
    NSParagraphStyle *style = [rendered attribute:NSParagraphStyleAttributeName atIndex:diagram.location effectiveRange:NULL];
    XCTAssertEqual([style alignment], NSCenterTextAlignment);
    NSRange next = [text rangeOfString:@"next block"];
    XCTAssertTrue([[text substringWithRange:NSMakeRange(NSMaxRange(diagram), next.location - NSMaxRange(diagram))] hasPrefix:@"\n\n"]);
}

- (CGFloat)luminanceOfColor:(NSColor *)color
{
    NSColor *rgb = [color colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    return 0.2126 * [rgb redComponent] + 0.7152 * [rgb greenComponent] + 0.0722 * [rgb blueComponent];
}

- (void)testDarkThemeUsesGitHubDarkPalette
{
    OMTheme *light = [OMTheme defaultThemeForDarkAppearance:NO];
    OMTheme *dark = [OMTheme defaultThemeForDarkAppearance:YES];
    XCTAssertFalse([light isDark]);
    XCTAssertTrue([dark isDark]);
    XCTAssertTrue([self luminanceOfColor:[dark baseTextColor]] > 0.8);
    XCTAssertTrue([self luminanceOfColor:[dark codeBackgroundColor]] < 0.15);
    XCTAssertNotNil([dark codeBorderColor]);
    XCTAssertNotNil([light blockquoteTextColor]);
    XCTAssertTrue([self luminanceOfColor:[dark linkColor]] > [self luminanceOfColor:[light linkColor]]);
}

- (void)testQuotedTextUsesTheThemesMutedColour
{
    OMTheme *dark = [OMTheme defaultThemeForDarkAppearance:YES];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:dark] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Plain text.\n\n> Quoted text.\n"];
    NSString *text = [rendered string];
    NSColor *plain = [rendered attribute:NSForegroundColorAttributeName atIndex:[text rangeOfString:@"Plain"].location effectiveRange:NULL];
    NSColor *quoted = [rendered attribute:NSForegroundColorAttributeName atIndex:[text rangeOfString:@"Quoted"].location effectiveRange:NULL];
    XCTAssertEqualObjects(quoted, [dark blockquoteTextColor]);
    XCTAssertFalse([quoted isEqual:plain]);
}

- (void)testDarkThemeMathIsDrawnInLightInkAndCachedApart
{
    if (!OMDMathToolchainAvailable()) {
        return;
    }
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setMathRenderingPolicy:OMMarkdownMathRenderingPolicyExternalTools];
    OMMarkdownRenderer *light = [[[OMMarkdownRenderer alloc] initWithTheme:[OMTheme defaultThemeForDarkAppearance:NO]
                                                             parsingOptions:options] autorelease];
    OMMarkdownRenderer *dark = [[[OMMarkdownRenderer alloc] initWithTheme:[OMTheme defaultThemeForDarkAppearance:YES]
                                                            parsingOptions:options] autorelease];
    NSTextAttachment *lightMath = [self firstAttachmentInRenderedString:[light attributedStringFromMarkdown:@"$w_9$"]];
    NSTextAttachment *darkMath = [self firstAttachmentInRenderedString:[dark attributedStringFromMarkdown:@"$w_9$"]];
    XCTAssertNotNil(lightMath);
    XCTAssertNotNil(darkMath);
    XCTAssertTrue(lightMath != darkMath, @"light and dark renders must not share a cache entry");

    NSImage *image = [(NSCell *)[darkMath attachmentCell] image];
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:[image TIFFRepresentation]];
    CGFloat inkLuminance = 0.0;
    NSUInteger inked = 0;
    NSInteger x = 0;
    for (; x < [bitmap pixelsWide]; x++) {
        NSInteger y = 0;
        for (; y < [bitmap pixelsHigh]; y++) {
            NSColor *pixel = [[bitmap colorAtX:x y:y] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
            if ([pixel alphaComponent] > 0.8) {
                inkLuminance += [self luminanceOfColor:pixel];
                inked += 1;
            }
        }
    }
    XCTAssertTrue(inked > 0);
    if (inked > 0) {
        XCTAssertTrue(inkLuminance / inked > 0.6, @"dark-theme math should be drawn in light ink");
    }
}

- (NSUInteger)countOfAttachmentsBeforeText:(NSString *)needle inRenderedString:(NSAttributedString *)rendered
{
    NSString *text = [rendered string];
    NSRange limit = [text rangeOfString:needle];
    NSUInteger count = 0;
    NSUInteger index = 0;
    for (; index < limit.location; index++) {
        if ([text characterAtIndex:index] == NSAttachmentCharacter) {
            count += 1;
        }
    }
    return count;
}

- (void)testBulletsChangeShapeWithDepth
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *text = [[renderer attributedStringFromMarkdown:@"- one\n  - two\n    - three\n"] string];
    XCTAssertTrue([text rangeOfString:@"• one"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"◦ two"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"▪ three"].location != NSNotFound);
}

- (void)testOnlyH1AndH2GetDrawnUnderlines
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:500.0];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"# One\n\nalpha\n\n## Two\n\nbeta\n\n### Three\n\ngamma\n\n---\n\ndelta\n"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"─"].location == NSNotFound, @"rules are drawn, not typed");
    XCTAssertEqual([self countOfAttachmentsBeforeText:@"alpha" inRenderedString:rendered], (NSUInteger)1);
    XCTAssertEqual([self countOfAttachmentsBeforeText:@"beta" inRenderedString:rendered], (NSUInteger)2);
    XCTAssertEqual([self countOfAttachmentsBeforeText:@"gamma" inRenderedString:rendered], (NSUInteger)2);
    XCTAssertEqual([self countOfAttachmentsBeforeText:@"delta" inRenderedString:rendered], (NSUInteger)3);
    NSTextAttachment *rule = [self firstAttachmentInRenderedString:rendered];
    NSSize size = [[rule attachmentCell] cellSize];
    XCTAssertTrue(size.width > 400.0 && size.width <= 500.0);
    XCTAssertTrue(size.height <= 4.0);
}

- (void)testHeadingSizesFollowGitHubScale
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"# Big\n\n### Mid\n\nbody text\n"];
    NSString *text = [rendered string];
    CGFloat body = [[rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"body"].location effectiveRange:NULL] pointSize];
    CGFloat h1 = [[rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"Big"].location effectiveRange:NULL] pointSize];
    CGFloat h3 = [[rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"Mid"].location effectiveRange:NULL] pointSize];
    XCTAssertEqualWithAccuracy(h1 / body, 2.0, 0.05);
    XCTAssertEqualWithAccuracy(h3 / body, 1.25, 0.05);
}

- (void)testBlockGapsAreTightButCodeBlankLinesKeepTheirHeight
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"First para.\n\nSecond para.\n\n```\nline one\n\nline three\n```\n"];
    NSString *text = [rendered string];
    NSUInteger gap = NSMaxRange([text rangeOfString:@"First para.\n"]);
    NSParagraphStyle *gapStyle = [rendered attribute:NSParagraphStyleAttributeName atIndex:gap effectiveRange:NULL];
    CGFloat body = [[rendered attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] pointSize];
    XCTAssertEqualWithAccuracy([gapStyle maximumLineHeight], body, 1.0, @"1em between paragraphs");

    NSUInteger beforeCode = NSMaxRange([text rangeOfString:@"Second para.\n"]);
    NSParagraphStyle *beforeCodeStyle = [rendered attribute:NSParagraphStyleAttributeName atIndex:beforeCode effectiveRange:NULL];
    XCTAssertTrue([beforeCodeStyle maximumLineHeight] > [gapStyle maximumLineHeight], @"room for the code background");

    NSUInteger codeBlank = NSMaxRange([text rangeOfString:@"line one\n"]);
    NSParagraphStyle *codeStyle = [rendered attribute:NSParagraphStyleAttributeName atIndex:codeBlank effectiveRange:NULL];
    XCTAssertTrue([codeStyle maximumLineHeight] == 0.0 || [codeStyle maximumLineHeight] > body, @"code keeps its blank line");

    NSParagraphStyle *paragraph = [rendered attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
    XCTAssertEqualWithAccuracy([paragraph lineHeightMultiple], 1.5, 0.01);

    NSParagraphStyle *codeLine = [rendered attribute:NSParagraphStyleAttributeName
                                             atIndex:[text rangeOfString:@"line one"].location
                                      effectiveRange:NULL];
    XCTAssertEqualWithAccuracy([codeLine firstLineHeadIndent], 20.0, 0.5, @"code text is padded inside a background flush with body text");
}

- (void)testGitHubAlertsRenderTitleAndColouredBar
{
    OMTheme *theme = [OMTheme defaultThemeForDarkAppearance:NO];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:theme] autorelease];
    NSString *markdown = @"> [!NOTE]\n> Useful information.\n\n> [!warning]\n> Careful here.\n\n> [!TIP] not alone on the line\n\n> Plain quote.\n";
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"[!NOTE]"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"[!warning]"].location == NSNotFound);
    XCTAssertTrue([text rangeOfString:@"Note\nUseful information."].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"Warning\nCareful here."].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"[!TIP] not alone on the line"].location != NSNotFound, @"the marker must stand alone");

    NSUInteger body = [text rangeOfString:@"Useful"].location;
    NSUInteger plain = [text rangeOfString:@"Plain quote"].location;
    XCTAssertEqualObjects([rendered attribute:NSForegroundColorAttributeName atIndex:body effectiveRange:NULL], [theme baseTextColor]);
    XCTAssertEqualObjects([rendered attribute:NSForegroundColorAttributeName atIndex:plain effectiveRange:NULL], [theme blockquoteTextColor]);

    NSColor *noteBar = [rendered attribute:OMMarkdownRendererBlockquoteColorAttributeName atIndex:body effectiveRange:NULL];
    NSColor *warningBar = [rendered attribute:OMMarkdownRendererBlockquoteColorAttributeName
                                      atIndex:[text rangeOfString:@"Careful"].location
                               effectiveRange:NULL];
    XCTAssertNotNil(noteBar);
    XCTAssertNotNil(warningBar);
    XCTAssertFalse([noteBar isEqual:warningBar]);
    XCTAssertNil([rendered attribute:OMMarkdownRendererBlockquoteColorAttributeName atIndex:plain effectiveRange:NULL]);

    NSUInteger title = [text rangeOfString:@"Note\n"].location;
    XCTAssertEqualObjects([rendered attribute:NSForegroundColorAttributeName atIndex:title effectiveRange:NULL], noteBar);
}

- (void)testAlertMarkerInsideANestedQuote
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *text = [[renderer attributedStringFromMarkdown:@"> outer\n>\n> > [!CAUTION]\n> > Inner alert.\n"] string];
    XCTAssertTrue([text rangeOfString:@"Caution\nInner alert."].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"outer"].location != NSNotFound);
}

- (void)testRangesOfBlocksEndingTheDocumentStayInsideTheText
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSUInteger length = [[renderer attributedStringFromMarkdown:@"Intro\n\n> Last quote.\n"] length];
    NSArray *quotes = [renderer blockquoteRanges];
    XCTAssertEqual([quotes count], (NSUInteger)1);
    XCTAssertTrue(NSMaxRange([[quotes firstObject] rangeValue]) <= length);

    length = [[renderer attributedStringFromMarkdown:@"Intro\n\n```\ncode\n```\n"] length];
    NSArray *code = [renderer codeBlockRanges];
    XCTAssertEqual([code count], (NSUInteger)1);
    XCTAssertTrue(NSMaxRange([[code firstObject] rangeValue]) <= length);
}

- (void)testEmojiShortcodesBecomeDrawableEmoji
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"Careful :warning:, done :white_check_mark:, party :tada:, code `:warning:`, url https://x.org/a:b:c and :not_a_code:."];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"done ✅,"].location != NSNotFound);
#if defined(GNUSTEP)
    XCTAssertTrue([text rangeOfString:@"Careful ⚠,"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@":tada:"].location != NSNotFound, @"emoji GNUstep can't draw stay as typed");
#else
    // gemoji's warning sign carries the emoji presentation selector;
    // Foundation matches it only as the whole grapheme.
    XCTAssertTrue([text rangeOfString:@"Careful ⚠️," options:NSLiteralSearch].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"party \U0001F389,"].location != NSNotFound, @"macOS draws every emoji");
    XCTAssertEqualObjects([[[renderer attributedStringFromMarkdown:@":rocket: :+1:"] string]
                              stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]],
                          @"\U0001F680 \U0001F44D");
#endif
    XCTAssertTrue([text rangeOfString:@"code :warning:"].location != NSNotFound, @"code spans are left alone");
    XCTAssertTrue([text rangeOfString:@"https://x.org/a:b:c"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@":not_a_code:"].location != NSNotFound);
    if ([NSFont fontWithName:@"Symbola" size:12.0] != nil) {
        NSFont *font = [rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"✅"].location effectiveRange:NULL];
        XCTAssertEqualObjects([font fontName], @"Symbola");
    }
}

- (void)testEmojiShortcodesStayAsTypedInLinkAddresses
{
    // :x: is in both tables, so this runs the same on GNUstep and macOS.
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"bare https://x.org/a:x:b angle <https://y.org/:x:/> www www.z.org/c:x:d text [no :x:](https://w.org/e:x:f)"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"https://x.org/a:x:b"].location != NSNotFound, @"autolink text is the address");
    XCTAssertTrue([text rangeOfString:@"https://y.org/:x:/"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"www.z.org/c:x:d"].location != NSNotFound);
    NSRange linkText = [text rangeOfString:@"no ❌"];
    XCTAssertTrue(linkText.location != NSNotFound, @"a link's own text still converts, as on GitHub");
    if (linkText.location != NSNotFound) {
        id target = [rendered attribute:NSLinkAttributeName atIndex:linkText.location effectiveRange:NULL];
        NSString *address = [target isKindOfClass:[NSURL class]] ? [target absoluteString] : target;
        XCTAssertEqualObjects(address, @"https://w.org/e:x:f", @"the target is untouched");
    }
}

- (void)testLinkAndImageTitlesBecomeToolTips
{
    NSString *path = [self writeTemporaryImage];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSString *markdown = [NSString stringWithFormat:@"[titled](https://a.example \"Read more\") [bare](https://b.example) ![pic](%@ \"A picture\")", path];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    XCTAssertEqualObjects([rendered attribute:NSToolTipAttributeName atIndex:[text rangeOfString:@"titled"].location effectiveRange:NULL], @"Read more");
    XCTAssertEqualObjects([rendered attribute:NSToolTipAttributeName atIndex:[text rangeOfString:@"bare"].location effectiveRange:NULL], @"https://b.example");
    unichar attachmentCharacter = NSAttachmentCharacter;
    NSUInteger image = [text rangeOfString:[NSString stringWithCharacters:&attachmentCharacter length:1]].location;
    XCTAssertEqualObjects([rendered attribute:NSToolTipAttributeName atIndex:image effectiveRange:NULL], @"A picture");
    [self removeFileIfPresent:path];
}

- (void)testLinkWithQueryRightAfterTheHostStaysALink
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"[q](http://example.com?foo=3#frag)"];
    id link = [rendered attribute:NSLinkAttributeName atIndex:0 effectiveRange:NULL];
    XCTAssertTrue([link isKindOfClass:[NSURL class]]);
    XCTAssertEqualObjects([link host], @"example.com");
    XCTAssertEqualObjects([link query], @"foo=3");
    XCTAssertEqualObjects([link fragment], @"frag");
}

#if defined(_WIN32)
// Network (UNC) paths as written in a document: "\\server\share\..." (which
// CommonMark unescapes to "\server\share\..."), "//server/share/..." and
// the unescaped form typed directly, all name the same file.
- (void)testNetworkPathLinksAreFilesOnTheShare
{
    OMMarkdownParsingOptions *options = [OMMarkdownParsingOptions defaultOptions];
    [options setBaseURL:[NSURL fileURLWithPath:@"C:\\docs" isDirectory:YES]];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil
                                                                parsingOptions:options] autorelease];
    NSArray *forms = [NSArray arrayWithObjects:@"[s](\\\\fileserver\\share\\docs\\spec.md)",
                                               @"[s](//fileserver/share/docs/spec.md)",
                                               @"[s](\\fileserver\\share\\docs\\spec.md)",
                                               @"[s](<\\\\fileserver/share\\docs/spec.md>)",
                                               nil];
    for (NSString *markdown in forms) {
        NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
        id link = [rendered attribute:NSLinkAttributeName atIndex:0 effectiveRange:NULL];
        XCTAssertTrue([link isKindOfClass:[NSURL class]], @"%@", markdown);
        XCTAssertTrue([link isFileURL], @"%@", markdown);
        XCTAssertEqualObjects([link path], @"\\\\fileserver\\share\\docs\\spec.md", @"%@", markdown);
    }

    // A document from the web can't link into a share.
    [options setBaseURL:[NSURL URLWithString:@"https://example.com/docs/"]];
    renderer = [[[OMMarkdownRenderer alloc] initWithTheme:nil parsingOptions:options] autorelease];
    NSAttributedString *web = [renderer attributedStringFromMarkdown:@"[s](\\\\fileserver\\share\\spec.md)"];
    XCTAssertNil([web attribute:NSLinkAttributeName atIndex:0 effectiveRange:NULL]);
}

- (void)testNetworkPathImagesLoadFromTheShare
{
    NSString *path = [self writeTemporaryImage];
    // The same file through the drive's administrative share.
    if ([path length] < 3 || [path characterAtIndex:1] != ':') {
        [self removeFileIfPresent:path];
        return;
    }
    NSString *rest = [[path substringFromIndex:2] stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    NSString *share = [NSString stringWithFormat:@"\\\\localhost\\%@$%@", [path substringToIndex:1], rest];
    if (![[NSFileManager defaultManager] fileExistsAtPath:share]) {
        // No administrative shares here (not an administrator).
        [self removeFileIfPresent:path];
        return;
    }

    NSString *escaped = [share stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    NSString *markdown = [NSString stringWithFormat:@"![a](%@)\n\n![b](%@)\n",
                          escaped, [share stringByReplacingOccurrencesOfString:@"\\" withString:@"/"]];
    NSURL *base = [NSURL fileURLWithPath:[path stringByDeletingLastPathComponent] isDirectory:YES];
    NSArray *urls = [OMMarkdownRenderer localImageURLsInMarkdown:markdown baseURL:base];
    XCTAssertEqual([urls count], (NSUInteger)1);
    XCTAssertEqualObjects([[urls lastObject] path], share);

    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:420.0];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSUInteger attachments = 0;
    NSUInteger index = 0;
    while (index < [rendered length]) {
        NSRange range;
        if ([rendered attribute:NSAttachmentAttributeName atIndex:index effectiveRange:&range] != nil) {
            attachments++;
        }
        index = NSMaxRange(range);
    }
    XCTAssertEqual(attachments, (NSUInteger)2);
    [self removeFileIfPresent:path];
}
#endif

// List markers draw in a font that has them: the theme's Helvetica may lack
// the circle and square bullets and the task boxes, which drew as "?". The
// two boxes come from the same font.
- (void)testListMarkersDrawInAFontThatHasThem
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"- one\n  - two\n    - three\n\n- [x] done\n- [ ] open\n"];
    NSString *text = [rendered string];
    unichar markers[4] = { 0x25E6, 0x25AA, 0x2611, 0x2610 };
    NSFont *boxFonts[2] = { nil, nil };
    // Coverage is checked where a fallback font is installed.
    BOOL fallbackInstalled = [NSFont fontWithName:@"DejaVuSans" size:12.0] != nil ||
                             [NSFont fontWithName:@"SegoeUISymbol" size:12.0] != nil;
#if !defined(GNUSTEP)
    // On macOS Apple Symbols is the covering fallback (#376).
    fallbackInstalled = fallbackInstalled || [NSFont fontWithName:@"AppleSymbols" size:12.0] != nil;
#endif
    NSUInteger i = 0;
    for (i = 0; i < 4; i++) {
        NSRange found = [text rangeOfString:[NSString stringWithCharacters:&markers[i] length:1]];
        XCTAssertTrue(found.location != NSNotFound);
        if (found.location == NSNotFound) {
            continue;
        }
        NSFont *font = [rendered attribute:NSFontAttributeName atIndex:found.location effectiveRange:NULL];
        NSCharacterSet *covered = [font coveredCharacterSet];
        if (covered != nil && fallbackInstalled) {
            XCTAssertTrue([covered characterIsMember:markers[i]], @"marker %04X in %@", markers[i], [font fontName]);
        }
        if (i >= 2) {
            boxFonts[i - 2] = font;
        }
    }
    XCTAssertEqualObjects([boxFonts[0] fontName], [boxFonts[1] fontName]);
}

#if !defined(GNUSTEP)
- (void)testWrappedListTextAlignsWithTextAfterMarker
{
    NSArray *items = [NSArray arrayWithObjects:
        @"- Wrapped bullet content continues for enough words to span more than one line at this width and reveal its text alignment.\n",
        @"- [ ] Wrapped open task content continues for enough words to span more than one line at this width and reveal its text alignment.\n",
        @"- [x] Wrapped checked task content continues for enough words to span more than one line at this width and reveal its text alignment.\n",
        @"100. Wrapped numbered content continues for enough words to span more than one line at this width and reveal its text alignment.\n",
        @"100. [x] Wrapped numbered task content continues for enough words to span more than one line at this width and reveal its text alignment.\n",
        @"- Outer item\n  - Wrapped nested content continues for enough words to span more than one line at this width and reveal its text alignment.\n",
        nil];
    CGFloat zooms[] = { 1.0, 1.4 };
    NSUInteger z = 0;
    for (; z < sizeof(zooms) / sizeof(zooms[0]); z++) {
        for (NSString *markdown in items) {
            OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
            [renderer setZoomScale:zooms[z]];
            [renderer setLayoutWidth:240.0];
            NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
            NSTextStorage *storage = [[[NSTextStorage alloc] initWithAttributedString:rendered] autorelease];
            NSLayoutManager *layout = [[[NSLayoutManager alloc] init] autorelease];
            NSTextContainer *container = [[[NSTextContainer alloc] initWithContainerSize:NSMakeSize(240.0, 10000.0)] autorelease];
            [container setLineFragmentPadding:0.0];
            [layout addTextContainer:container];
            [storage addLayoutManager:layout];
            [layout ensureLayoutForTextContainer:container];

            NSString *text = [rendered string];
            NSRange word = [text rangeOfString:@"Wrapped"];
            XCTAssertNotEqual(word.location, (NSUInteger)NSNotFound, @"%@", markdown);
            if (word.location == NSNotFound) {
                continue;
            }
            NSUInteger firstTextGlyph = [layout glyphIndexForCharacterAtIndex:word.location];
            NSRange firstLineGlyphs;
            [layout lineFragmentUsedRectForGlyphAtIndex:firstTextGlyph effectiveRange:&firstLineGlyphs];
            NSUInteger continuation = NSMaxRange(firstLineGlyphs);
            NSRange paragraph = [text paragraphRangeForRange:NSMakeRange(word.location, 0)];
            NSUInteger paragraphEnd = [layout glyphIndexForCharacterAtIndex:NSMaxRange(paragraph) - 1];
            XCTAssertLessThan(continuation, paragraphEnd, @"list item did not wrap: %@", markdown);
            if (continuation >= paragraphEnd) {
                continue;
            }
            CGFloat firstX = [layout locationForGlyphAtIndex:firstTextGlyph].x;
            CGFloat continuationX = [layout locationForGlyphAtIndex:continuation].x;
            XCTAssertEqualWithAccuracy(firstX, continuationX, 0.35,
                                       @"%@ at %.1fx: %.2f vs %.2f", markdown, zooms[z], firstX, continuationX);
        }
    }
}
- (void)testSecondParagraphAlignsWithWrappedListText
{
    NSArray *items = [NSArray arrayWithObjects:
        @"- Wrapped bullet content continues for enough words to span more than one line at a narrow preview width.\n\n  Follow-up paragraph inside this same item.\n",
        @"- [x] Wrapped checked task content continues for enough words to span more than one line at a narrow preview width.\n\n  Follow-up paragraph inside this same item.\n",
        nil];
    CGFloat zooms[] = { 1.0, 1.4 };
    NSUInteger z = 0;
    for (; z < sizeof(zooms) / sizeof(zooms[0]); z++) {
        for (NSString *markdown in items) {
            OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
            [renderer setZoomScale:zooms[z]];
            [renderer setLayoutWidth:240.0];
            NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
            NSString *text = [rendered string];
            NSRange first = [text rangeOfString:@"Wrapped"];
            NSRange second = [text rangeOfString:@"Follow-up"];
            XCTAssertNotEqual(first.location, (NSUInteger)NSNotFound);
            XCTAssertNotEqual(second.location, (NSUInteger)NSNotFound);
            if (first.location == NSNotFound || second.location == NSNotFound) {
                continue;
            }
            NSTextStorage *storage = [[[NSTextStorage alloc] initWithAttributedString:rendered] autorelease];
            NSLayoutManager *layout = [[[NSLayoutManager alloc] init] autorelease];
            NSTextContainer *container = [[[NSTextContainer alloc] initWithContainerSize:NSMakeSize(240.0, 10000.0)] autorelease];
            [container setLineFragmentPadding:0.0];
            [layout addTextContainer:container];
            [storage addLayoutManager:layout];
            [layout ensureLayoutForTextContainer:container];
            CGFloat firstX = [layout locationForGlyphAtIndex:[layout glyphIndexForCharacterAtIndex:first.location]].x;
            CGFloat secondX = [layout locationForGlyphAtIndex:[layout glyphIndexForCharacterAtIndex:second.location]].x;
            XCTAssertEqualWithAccuracy(firstX, secondX, 0.35,
                                       @"%@ at %.1fx: %.2f vs %.2f", markdown, zooms[z], firstX, secondX);
        }
    }
}
#endif

#if defined(GNUSTEP)
// A character of the text the body font lacks draws in a font that has it:
// the footnote back-link's U+21A9 drew as "?" on Windows (#252), in Tahoma
// and in Segoe UI alike.
- (void)testTextCharactersDrawInAFontThatHasThem
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"A note.[^1] And *an → arrow*.\n\n[^1]: The note.\n"];
    NSString *text = [rendered string];
    BOOL fallbackInstalled = [NSFont fontWithName:@"DejaVuSans" size:12.0] != nil ||
                             [NSFont fontWithName:@"SegoeUISymbol" size:12.0] != nil;
    if (!fallbackInstalled) {
        return;
    }
    unichar characters[2] = { 0x21A9, 0x2192 };
    NSUInteger i = 0;
    for (i = 0; i < 2; i++) {
        NSRange found = [text rangeOfString:[NSString stringWithCharacters:&characters[i] length:1]];
        XCTAssertTrue(found.location != NSNotFound);
        if (found.location == NSNotFound) {
            continue;
        }
        NSFont *font = [rendered attribute:NSFontAttributeName atIndex:found.location effectiveRange:NULL];
        XCTAssertTrue([[font coveredCharacterSet] characterIsMember:characters[i]],
                      @"%04X in %@", characters[i], [font fontName]);
    }
    // The ASCII around them keeps the body font.
    NSFont *body = [rendered attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    XCTAssertEqualObjects([body fontName], [[[renderer theme] baseFont] fontName]);
}
#endif

#if defined(_WIN32)
// On Windows the default theme's Helvetica is Segoe UI: GNUstep drew
// Tahoma for it, which has no italic face, so emphasis drew upright (#252).
- (void)testWindowsEmphasisIsItalic
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    if ([NSFont fontWithName:@"SegoeUI" size:12.0] == nil) {
        return;
    }
    XCTAssertEqualObjects([[[renderer theme] baseFont] familyName], @"Segoe UI");
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:@"Some *emphasis* and ***both***.\n"];
    NSString *text = [rendered string];
    NSFontManager *manager = [NSFontManager sharedFontManager];
    NSFont *emphasis = [rendered attribute:NSFontAttributeName
                                   atIndex:[text rangeOfString:@"emphasis"].location
                            effectiveRange:NULL];
    XCTAssertTrue(([manager traitsOfFont:emphasis] & NSItalicFontMask) != 0, @"%@", [emphasis fontName]);
    NSFont *both = [rendered attribute:NSFontAttributeName
                               atIndex:[text rangeOfString:@"both"].location
                        effectiveRange:NULL];
    NSFontTraitMask traits = [manager traitsOfFont:both];
    XCTAssertTrue((traits & NSItalicFontMask) != 0 && (traits & NSBoldFontMask) != 0, @"%@", [both fontName]);
}
#endif

// Images in table cells are scaled to their column: sized for the whole
// text width, they ran past their cell and pushed the next cell's image
// onto a line of its own (#83).
- (void)testTableCellImagesFitTheirColumns
{
    NSString *left = [self writeTemporaryImageWithSize:NSMakeSize(800.0, 400.0)];
    NSString *right = [self writeTemporaryImageWithSize:NSMakeSize(800.0, 400.0)];
    NSString *markdown = [NSString stringWithFormat:@"| Left | Right |\n|:---:|:---:|\n| ![l](%@) | ![r](%@) |\n", left, right];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:600.0];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    OMTextTable *table = [self textTableInRenderedString:rendered range:NULL];
    XCTAssertNotNil(table);
    NSArray *edges = [table columnEdges];
    XCTAssertEqual([edges count], (NSUInteger)3);

    NSString *text = [rendered string];
    unichar attachmentCharacter = NSAttachmentCharacter;
    NSString *attachmentString = [NSString stringWithCharacters:&attachmentCharacter length:1];
    NSRange first = [text rangeOfString:attachmentString];
    XCTAssertTrue(first.location != NSNotFound);
    NSRange second = [text rangeOfString:attachmentString options:0
                                   range:NSMakeRange(NSMaxRange(first), [text length] - NSMaxRange(first))];
    XCTAssertTrue(second.location != NSNotFound);
    if (first.location == NSNotFound || second.location == NSNotFound || [edges count] < 3) {
        [self removeFileIfPresent:left];
        [self removeFileIfPresent:right];
        return;
    }
    // Both on the row's first line: no newline between them.
    NSRange between = NSMakeRange(NSMaxRange(first), second.location - NSMaxRange(first));
    XCTAssertEqual([[text substringWithRange:between] rangeOfString:@"\n"].location, (NSUInteger)NSNotFound);
    NSUInteger indexes[2] = { first.location, second.location };
    NSUInteger column = 0;
    for (column = 0; column < 2; column++) {
        NSTextAttachment *attachment = [rendered attribute:NSAttachmentAttributeName atIndex:indexes[column] effectiveRange:NULL];
        NSSize size = [(NSTextAttachmentCell *)[attachment attachmentCell] cellSize];
        CGFloat columnWidth = [[edges objectAtIndex:column + 1] doubleValue] - [[edges objectAtIndex:column] doubleValue];
        XCTAssertTrue(size.width <= columnWidth, @"image %.0f wide in a %.0f column", size.width, columnWidth);
        XCTAssertEqualWithAccuracy(size.width / size.height, 2.0, 0.05);
    }
    [self removeFileIfPresent:left];
    [self removeFileIfPresent:right];
}

// The safe HTML subset (#65), the default: inline tags style the text that
// follows until they close, and the tags themselves aren't shown.
- (void)testSafeInlineHTMLStylesTextAndHidesTags
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"A <b>bold</b> word, <kbd>Ctrl</kbd>, E = mc<sup>2</sup>, <a href=\"https://example.com\">link</a>,<br>\nand <span>plain</span> &amp; done."];
    NSString *text = [rendered string];
    XCTAssertEqual([text rangeOfString:@"<"].location, (NSUInteger)NSNotFound);
    XCTAssertTrue([text rangeOfString:@"& done"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"link,\nand plain"].location != NSNotFound);

    NSUInteger bold = [text rangeOfString:@"bold"].location;
    NSUInteger after = [text rangeOfString:@" word"].location;
    NSFont *boldFont = [rendered attribute:NSFontAttributeName atIndex:bold effectiveRange:NULL];
    NSFont *plainFont = [rendered attribute:NSFontAttributeName atIndex:after effectiveRange:NULL];
    XCTAssertTrue(([[NSFontManager sharedFontManager] traitsOfFont:boldFont] & NSBoldFontMask) != 0);
    XCTAssertTrue(([[NSFontManager sharedFontManager] traitsOfFont:plainFont] & NSBoldFontMask) == 0);

    NSFont *keyFont = [rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"Ctrl"].location effectiveRange:NULL];
    XCTAssertTrue([keyFont isFixedPitch] || ![[keyFont familyName] isEqualToString:[plainFont familyName]]);
    XCTAssertEqualObjects([rendered attribute:NSSuperscriptAttributeName
                                      atIndex:[text rangeOfString:@"2,"].location effectiveRange:NULL],
                          [NSNumber numberWithInt:1]);
    id url = [rendered attribute:NSLinkAttributeName atIndex:[text rangeOfString:@"link"].location effectiveRange:NULL];
    XCTAssertEqualObjects([url absoluteString], @"https://example.com");
    XCTAssertNil([rendered attribute:@"OMHTMLStyleStack" atIndex:bold effectiveRange:NULL]);
}

- (void)testSafeBlockHTMLCentresAndSizesImages
{
    NSString *path = [self writeTemporaryImageWithSize:NSMakeSize(400.0, 200.0)];
    NSString *markdown = [NSString stringWithFormat:@"<p align=\"center\">\n  <img src=\"%@\" width=\"100\" alt=\"Logo\">\n</p>\n<h1 align=\"center\">Title</h1>\n\nTail.", path];
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setLayoutWidth:800.0];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:markdown];
    NSString *text = [rendered string];
    XCTAssertEqual([text rangeOfString:@"<"].location, (NSUInteger)NSNotFound);
    unichar attachmentCharacter = NSAttachmentCharacter;
    NSUInteger image = [text rangeOfString:[NSString stringWithCharacters:&attachmentCharacter length:1]].location;
    XCTAssertTrue(image != NSNotFound);
    if (image != NSNotFound) {
        NSTextAttachment *attachment = [rendered attribute:NSAttachmentAttributeName atIndex:image effectiveRange:NULL];
        NSSize size = [(NSTextAttachmentCell *)[attachment attachmentCell] cellSize];
        XCTAssertEqualWithAccuracy(size.width, 100.0, 1.0);
        XCTAssertEqualWithAccuracy(size.height, 50.0, 1.0);
        NSParagraphStyle *style = [rendered attribute:NSParagraphStyleAttributeName atIndex:image effectiveRange:NULL];
        XCTAssertEqual([style alignment], NSCenterTextAlignment);
    }
    NSUInteger title = [text rangeOfString:@"Title"].location;
    XCTAssertTrue(title != NSNotFound);
    if (title != NSNotFound) {
        NSParagraphStyle *style = [rendered attribute:NSParagraphStyleAttributeName atIndex:title effectiveRange:NULL];
        XCTAssertEqual([style alignment], NSCenterTextAlignment);
        NSFont *titleFont = [rendered attribute:NSFontAttributeName atIndex:title effectiveRange:NULL];
        NSFont *tailFont = [rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"Tail"].location effectiveRange:NULL];
        XCTAssertTrue([titleFont pointSize] > [tailFont pointSize]);
    }
    [self removeFileIfPresent:path];
}

- (void)testSafeBlockHTMLDropsScriptsAndCommentsKeepsDetails
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *rendered = [renderer attributedStringFromMarkdown:
        @"<details>\n<summary>More</summary>\n\nInside **text**.\n\n</details>\n\n<script>alert('no')</script>\n\n<!-- hidden -->\n\n<div><custom-tag>kept</custom-tag> &copy; 2026</div>\n"];
    NSString *text = [rendered string];
    XCTAssertTrue([text rangeOfString:@"More"].location != NSNotFound);
    XCTAssertTrue([text rangeOfString:@"Inside text."].location != NSNotFound);
    XCTAssertEqual([text rangeOfString:@"alert"].location, (NSUInteger)NSNotFound);
    XCTAssertEqual([text rangeOfString:@"hidden"].location, (NSUInteger)NSNotFound);
    XCTAssertTrue([text rangeOfString:@"kept © 2026"].location != NSNotFound);
    XCTAssertEqual([text rangeOfString:@"<"].location, (NSUInteger)NSNotFound);
    NSFont *summaryFont = [rendered attribute:NSFontAttributeName atIndex:[text rangeOfString:@"More"].location effectiveRange:NULL];
    XCTAssertTrue(([[NSFontManager sharedFontManager] traitsOfFont:summaryFont] & NSBoldFontMask) != 0);
}

@end
