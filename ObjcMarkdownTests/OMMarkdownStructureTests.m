// ObjcMarkdownTests
// SPDX-License-Identifier: GPL-2.0-or-later

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import "OMMarkdownRenderer.h"

@interface OMMarkdownStructureTests : XCTestCase
@end

@implementation OMMarkdownStructureTests

- (NSAttributedString *)render:(NSString *)markdown
{
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setMarksMarkdownStructure:YES];
    return [renderer attributedStringFromMarkdown:markdown];
}

- (NSString *)markdownOfAll:(NSString *)markdown
{
    NSAttributedString *text = [self render:markdown];
    return OMMarkdownForAttributedStringRange(text, NSMakeRange(0, [text length]));
}

// From the first character of start to the last of end, in the rendered text.
- (NSRange)rangeIn:(NSAttributedString *)text from:(NSString *)start to:(NSString *)end
{
    NSRange first = [[text string] rangeOfString:start];
    NSRange last = [[text string] rangeOfString:end
                                        options:0
                                          range:NSMakeRange(first.location, [text length] - first.location)];
    XCTAssertTrue(first.location != NSNotFound && last.location != NSNotFound, @"%@ ... %@ not in %@", start, end, [text string]);
    if (first.location == NSNotFound || last.location == NSNotFound) {
        return NSMakeRange(0, 0);
    }
    return NSMakeRange(first.location, NSMaxRange(last) - first.location);
}

- (NSString *)markdownOf:(NSString *)markdown from:(NSString *)start to:(NSString *)end
{
    NSAttributedString *text = [self render:markdown];
    return OMMarkdownForAttributedStringRange(text, [self rangeIn:text from:start to:end]);
}

- (void)testInlineMarksRoundTrip
{
    NSString *markdown = @"Some **bold**, *em*, ~~gone~~, `code` and [a link](https://example.com \"Ex\").";
    XCTAssertEqualObjects([self markdownOfAll:markdown], markdown);
}

- (void)testBlocksRoundTrip
{
    NSString *markdown = @"# Title\n\n"
                         @"A paragraph.\n\n"
                         @"- one\n- two\n  - nested\n\n"
                         @"3. three\n4. four\n\n"
                         @"> quoted *text*\n\n"
                         @"```objc\nint x = 1;\n\nreturn x;\n```\n\n"
                         @"- [ ] open\n- [x] done\n\n"
                         @"---\n\n"
                         @"After.";
    XCTAssertEqualObjects([self markdownOfAll:markdown], markdown);
}

- (void)testAlertAndFootnoteRoundTrip
{
    NSString *markdown = @"> [!NOTE]\n> Be careful.\n\nSee this[^1].\n\n[^1]: The note.";
    XCTAssertEqualObjects([self markdownOfAll:markdown], markdown);
}

- (void)testSelectionInsideBoldGivesBold
{
    XCTAssertEqualObjects([self markdownOf:@"**bold** text" from:@"bold" to:@"bold"], @"**bold**");
    XCTAssertEqualObjects([self markdownOf:@"**bold** text" from:@"ld" to:@"te"], @"**ld** te");
}

- (void)testSelectionInsideLinkKeepsDestination
{
    XCTAssertEqualObjects([self markdownOf:@"Go [over there](<https://example.com/a b>) now" from:@"there" to:@"now"],
                          @"[there](<https://example.com/a b>) now");
}

- (void)testSelectionFromParagraphIntoListItem
{
    NSString *markdown = @"Intro text here.\n\n- first item\n- second item\n\nOutro.";
    XCTAssertEqualObjects([self markdownOf:markdown from:@"text" to:@"second"],
                          @"text here.\n\n- first item\n- second");
}

- (void)testSelectionInsideNestedItemStandsAlone
{
    NSString *markdown = @"- outer\n  - inner one\n  - inner two\n- next";
    XCTAssertEqualObjects([self markdownOf:markdown from:@"one" to:@"two"], @"- one\n- inner two");
}

- (void)testSelectionInsideCodeBlockKeepsFence
{
    NSString *markdown = @"```python\nfirst = 1\nsecond = 2\nthird = 3\n```";
    XCTAssertEqualObjects([self markdownOf:markdown from:@"second" to:@"2"], @"```python\nsecond = 2\n```");
}

- (void)testTableIsWrittenWhole
{
    NSString *table = @"| a | b |\n| --- | --- |\n| 1 | 2 |";
    NSString *markdown = [NSString stringWithFormat:@"Before.\n\n%@\n\nAfter.", table];
    NSAttributedString *text = [self render:markdown];
    NSString *result = OMMarkdownForAttributedStringRange(text, NSMakeRange(0, [text length]));
    XCTAssertTrue([result hasPrefix:@"Before.\n\n"], @"%@", result);
    XCTAssertTrue([result hasSuffix:@"\n\nAfter."], @"%@", result);
    XCTAssertTrue([result rangeOfString:@"| a | b |"].location != NSNotFound, @"%@", result);
}

- (void)testLiteralMarkdownCharactersAreEscaped
{
    NSString *markdown = @"2 * 3, a \\*star\\*, snake_case, \\_x\\_ and \\[x\\] cost \\$5";
    XCTAssertEqualObjects([self markdownOfAll:markdown], markdown);
}

- (void)testHeadingKeepsLevel
{
    XCTAssertEqualObjects([self markdownOf:@"### Some heading\n\nText" from:@"heading" to:@"Text"],
                          @"### heading\n\nText");
}

- (void)testHardBreakNestingAndCodeWithBackticks
{
    NSString *markdown = @"Line one\\\nline two with ***both*** and **bold [link](https://example.com)** and ``a `tick` b``.";
    XCTAssertEqualObjects([self markdownOfAll:markdown], markdown);
}

- (void)testImagesAndMathKeepTheirMarkdown
{
    NSString *markdown = @"An ![alt text](missing-image.png) image and $x^2$ inline.\n\n$$\na+b\n$$";
    NSString *result = [self markdownOfAll:markdown];
    XCTAssertTrue([result rangeOfString:@"![alt text](missing-image.png)"].location != NSNotFound, @"%@", result);
    XCTAssertTrue([result rangeOfString:@"$x^2$"].location != NSNotFound, @"%@", result);
    XCTAssertTrue([result rangeOfString:@"a+b"].location != NSNotFound, @"%@", result);
    XCTAssertTrue([result rangeOfString:@"$$"].location != NSNotFound, @"%@", result);
}

- (void)testHTMLBlockIsWrittenAsHTML
{
    NSString *markdown = @"<details>\n<summary>More</summary>\n\nHidden text.\n\n</details>";
    NSString *result = [self markdownOfAll:markdown];
    XCTAssertTrue([result hasPrefix:@"<details>\n<summary>More</summary>"], @"%@", result);
    XCTAssertTrue([result rangeOfString:@"Hidden text."].location != NSNotFound, @"%@", result);
}

// Two identical pieces written as Markdown, side by side, stay two.
- (void)testIdenticalNeighboursStayTwo
{
    NSString *result = [self markdownOfAll:@"See[^1][^1] and ![a](missing.png)![a](missing.png).\n\n[^1]: Note."];
    XCTAssertTrue([result hasPrefix:@"See[^1][^1] and "], @"%@", result);
    XCTAssertTrue([result rangeOfString:@"![a](missing.png)![a](missing.png)"].location != NSNotFound, @"%@", result);
}

// The chat's case (aimanager): two rendered messages appended to one text
// storage, an app header between them without the attribute, fonts and
// paragraph styles changed afterwards; a selection from the middle of the
// first to the middle of the second.
- (void)testTwoRenderedMessagesWithHeaderInOneTextStorage
{
    NSAttributedString *first = [self render:@"First **message** has\n\n- a list\n- of items"];
    NSAttributedString *second = [self render:@"Second message with `code` and *more*."];
    NSTextStorage *storage = [[[NSTextStorage alloc] init] autorelease];
    [storage appendAttributedString:[[[NSAttributedString alloc] initWithString:@"Daniel 10:00\n"] autorelease]];
    [storage appendAttributedString:first];
    [storage appendAttributedString:[[[NSAttributedString alloc] initWithString:@"\n\nClaude 10:01\n"] autorelease]];
    [storage appendAttributedString:second];
    NSMutableParagraphStyle *style = [[[NSMutableParagraphStyle alloc] init] autorelease];
    [style setHeadIndent:30.0];
    [storage addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:20.0] range:NSMakeRange(0, [storage length])];
    [storage addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0, [storage length])];

    NSRange range = [self rangeIn:storage from:@"message has" to:@"with"];
    XCTAssertEqualObjects(OMMarkdownForAttributedStringRange(storage, range),
                          @"**message** has\n\n- a list\n- of items\n\nClaude 10:01\n\nSecond message with");
}

// Average milliseconds per render over renders [from, to) of 300, every
// result kept alive, as a chat keeps its messages.
- (void)timeRendersWithMarks:(BOOL)marks first:(double *)first last:(double *)last
{
    NSString *message = @"## Status\n\n"
                        @"The **build** passed on *Linux* and `macOS`; see [the run](https://example.com/run/1).\n\n"
                        @"- one item\n- two item with **bold**\n  - nested [link](https://example.com/n)\n\n"
                        @"1. first\n2. second\n\n"
                        @"> A quote with `code`.\n\n"
                        @"```sh\nmake test\n```\n\n"
                        @"| a | b |\n| --- | --- |\n| 1 | 2 |\n\n"
                        @"Done.";
    OMMarkdownRenderer *renderer = [[[OMMarkdownRenderer alloc] init] autorelease];
    [renderer setMarksMarkdownStructure:marks];
    NSMutableArray *kept = [NSMutableArray array];
    double firstTotal = 0.0;
    double lastTotal = 0.0;
    NSUInteger i = 0;
    for (; i < 300; i++) {
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSDate *start = [NSDate date];
        NSAttributedString *text = [renderer attributedStringFromMarkdown:message];
        double ms = -[start timeIntervalSinceNow] * 1000.0;
        [kept addObject:text];
        [pool release];
        if (i < 20) {
            firstTotal += ms;
        } else if (i >= 280) {
            lastTotal += ms;
        }
    }
    *first = firstTotal / 20.0;
    *last = lastTotal / 20.0;
}

// GNUstep keeps every live attribute dictionary in one table hashed by its
// count: marks that were new objects per block made each render slower than
// the last while the earlier ones stayed alive (130 ms by render 300).
- (void)testMarksDontSlowLaterRendersDown
{
    double offFirst = 0.0, offLast = 0.0, onFirst = 0.0, onLast = 0.0;
    [self timeRendersWithMarks:NO first:&offFirst last:&offLast];
    [self timeRendersWithMarks:YES first:&onFirst last:&onLast];
    NSLog(@"OMMarkdownStructure timing ms/render: marks off %.2f -> %.2f, marks on %.2f -> %.2f",
          offFirst, offLast, onFirst, onLast);
    XCTAssertLessThan(onLast, MAX(onFirst, offFirst) * 6.0 + 1.0,
                      @"marks on: %.2f -> %.2f ms (off: %.2f -> %.2f)", onFirst, onLast, offFirst, offLast);
}

- (void)testOffByDefaultAndShowsTheSameText
{
    NSString *markdown = @"# Title\n\nSome **bold** and a [link](https://example.com).\n\n- item\n\n> quote";
    OMMarkdownRenderer *plain = [[[OMMarkdownRenderer alloc] init] autorelease];
    NSAttributedString *unmarked = [plain attributedStringFromMarkdown:markdown];
    NSAttributedString *marked = [self render:markdown];
    XCTAssertEqualObjects([marked string], [unmarked string]);

    BOOL found = NO;
    NSUInteger index = 0;
    while (index < [unmarked length]) {
        NSRange effective;
        if ([unmarked attribute:OMMarkdownRendererStructureAttributeName atIndex:index effectiveRange:&effective] != nil) {
            found = YES;
            break;
        }
        index = NSMaxRange(effective);
    }
    XCTAssertFalse(found);
    // Without the attribute the text is copied as it is.
    XCTAssertEqualObjects(OMMarkdownForAttributedStringRange(unmarked, [self rangeIn:unmarked from:@"Some" to:@"bold"]),
                          @"Some bold");
}

@end
