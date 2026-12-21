// ObjcMarkdown
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "OMMarkdownRenderer.h"
#import "OMMarkdownRendererInternal.h"
#import "OMFontSupport.h"
#include "OMEmojiShortcodes.inc"
#if !defined(GNUSTEP)
#include "OMEmojiShortcodesAll.inc"
#endif

NSString * const OMMarkdownRendererMathArtifactsDidWarmNotification = @"OMMarkdownRendererMathArtifactsDidWarmNotification";
NSString * const OMMarkdownRendererRemoteImagesDidWarmNotification = @"OMMarkdownRendererRemoteImagesDidWarmNotification";
NSString * const OMMarkdownRendererAnchorSourceStartLineKey = @"sourceStartLine";
NSString * const OMMarkdownRendererAnchorSourceEndLineKey = @"sourceEndLine";
NSString * const OMMarkdownRendererAnchorTargetStartKey = @"targetStart";
NSString * const OMMarkdownRendererAnchorTargetLengthKey = @"targetLength";
NSString * const OMMarkdownRendererAnchorBlockIDKey = @"blockID";
NSString * const OMMarkdownRendererHeadingLevelKey = @"OMMarkdownRendererHeadingLevel";
NSString * const OMMarkdownRendererHeadingTitleKey = @"OMMarkdownRendererHeadingTitle";
NSString * const OMMarkdownRendererHeadingAnchorKey = @"OMMarkdownRendererHeadingAnchor";
NSString * const OMMarkdownRendererHeadingRangeKey = @"OMMarkdownRendererHeadingRange";
NSString * const OMMarkdownRendererHeadingSourceLineKey = @"OMMarkdownRendererHeadingSourceLine";
NSString * const OMMarkdownRendererHeadingAnchorAttributeName = @"OMMarkdownRendererHeadingAnchor";
NSString * const OMMarkdownRendererFootnoteAnchorAttributeName = @"OMMarkdownRendererFootnoteAnchor";
NSString * const OMMarkdownRendererBlockquoteColorAttributeName = @"OMMarkdownRendererBlockquoteColor";
NSString * const OMMarkdownRendererDisplayMathSourceAttributeName = @"OMMarkdownRendererDisplayMathSource";
NSString * const OMMarkdownRendererTaskItemCheckedKey = @"OMMarkdownRendererTaskItemChecked";
NSString * const OMMarkdownRendererTaskItemSourceLineKey = @"OMMarkdownRendererTaskItemSourceLine";
NSString * const OMMarkdownRendererTaskItemSourceLocationKey = @"OMMarkdownRendererTaskItemSourceLocation";
NSString * const OMMarkdownRendererTaskItemAttributeName = @"OMMarkdownRendererTaskItem";
NSString * const OMMarkdownRendererDiagramRangeKey = @"OMMarkdownRendererDiagramRange";
NSString * const OMMarkdownRendererDiagramSourceKey = @"OMMarkdownRendererDiagramSource";


// Indent of a list item's content, so every block in an item (not only its
// first line) lines up under the item's text. Zero outside lists.
static NSString * const OMListContentIndentKey = @"contentIndent";

CGFloat OMListContentIndent(const OMRenderContext *renderContext, CGFloat scale)
{
    NSArray *listStack = renderContext != NULL ? renderContext->listStack : nil;
    NSNumber *measured = [[listStack lastObject] objectForKey:OMListContentIndentKey];
    if (measured != nil) {
        return (CGFloat)[measured doubleValue];
    }
    NSUInteger depth = [listStack count];
    return depth > 0 ? ((CGFloat)depth * 18.0 + 20.0) * scale : 0.0;
}


NSTimeInterval OMNow(void)
{
    return [NSDate timeIntervalSinceReferenceDate];
}

static BOOL OMTruthyFlagValue(NSString *value)
{
    if (value == nil) {
        return NO;
    }
    NSString *lower = [[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    return [lower isEqualToString:@"1"] ||
           [lower isEqualToString:@"true"] ||
           [lower isEqualToString:@"yes"] ||
           [lower isEqualToString:@"on"];
}

static BOOL OMPerformanceLoggingEnabled(void)
{
    static dispatch_once_t onceToken;
    static BOOL enabled = NO;
    dispatch_once(&onceToken, ^{
        NSDictionary *environment = [[NSProcessInfo processInfo] environment];
        NSString *flag = [environment objectForKey:@"OMD_PERF_LOG"];
        if (flag == nil || [flag length] == 0) {
            flag = [environment objectForKey:@"OBJCMARKDOWN_PERF_LOG"];
        }
        if (flag != nil && [flag length] > 0) {
            enabled = OMTruthyFlagValue(flag);
        } else {
            enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"ObjcMarkdownPerfLog"];
        }
    });
    return enabled;
}


OMMarkdownParsingOptions *OMRenderContextParsingOptions(const OMRenderContext *renderContext)
{
    if (renderContext == NULL) {
        return nil;
    }
    return renderContext->parsingOptions;
}

BOOL OMShouldParseMathSpans(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return YES;
    }
    return [options mathRenderingPolicy] != OMMarkdownMathRenderingPolicyDisabled;
}

BOOL OMNativeDiagramRenderingEnabled(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return YES;
    }
    return [options diagramRenderingPolicy] == OMMarkdownDiagramRenderingPolicyNative;
}

BOOL OMExternalMathRenderingEnabled(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return NO;
    }
    return [options mathRenderingPolicy] == OMMarkdownMathRenderingPolicyExternalTools;
}

NSUInteger OMMathMaximumFormulaLength(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil || [options maximumMathFormulaLength] == 0) {
        return 2048;
    }
    return [options maximumMathFormulaLength];
}

NSTimeInterval OMExternalToolTimeout(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return 4.0;
    }
    NSTimeInterval timeout = [options externalToolTimeout];
    if (timeout <= 0.0) {
        return 4.0;
    }
    return timeout;
}

BOOL OMShouldRenderImages(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return YES;
    }
    return [options renderImages];
}

BOOL OMShouldAllowRemoteImages(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return NO;
    }
    return [options allowRemoteImages];
}

static NSSet *OMAllowedImageSchemes(void)
{
    static NSSet *schemes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        schemes = [[NSSet alloc] initWithObjects:@"file", @"http", @"https", nil];
    });
    return schemes;
}

static NSSet *OMAllowedLinkSchemes(void)
{
    static NSSet *schemes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        schemes = [[NSSet alloc] initWithObjects:@"file", @"http", @"https", @"mailto", nil];
    });
    return schemes;
}

static BOOL OMURLUsesAllowedScheme(NSURL *url, NSSet *allowedSchemes)
{
    if (url == nil || allowedSchemes == nil) {
        return NO;
    }
    NSString *scheme = [[url scheme] lowercaseString];
    if (scheme == nil || [scheme length] == 0) {
        return NO;
    }
    return [allowedSchemes containsObject:scheme];
}

BOOL OMURLUsesAllowedImageScheme(NSURL *url)
{
    return OMURLUsesAllowedScheme(url, OMAllowedImageSchemes());
}

BOOL OMURLUsesAllowedLinkScheme(NSURL *url)
{
    return OMURLUsesAllowedScheme(url, OMAllowedLinkSchemes());
}

BOOL OMShouldApplyCodeSyntaxHighlighting(const OMRenderContext *renderContext)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options != nil && ![options codeSyntaxHighlightingEnabled]) {
        return NO;
    }
    return YES;
}

static OMMarkdownHTMLPolicy OMHTMLPolicyForBlockNode(const OMRenderContext *renderContext,
                                                     BOOL blockNode)
{
    OMMarkdownParsingOptions *options = OMRenderContextParsingOptions(renderContext);
    if (options == nil) {
        return OMMarkdownHTMLPolicyRenderSafeSubset;
    }
    return blockNode ? [options blockHTMLPolicy] : [options inlineHTMLPolicy];
}


// -convertFont:toHaveTrait: ran for every bold or italic span, about a
// sixth of a render on macOS (#346), and a document asks for the same few
// conversions over and over. Keyed by font and traits; renders may run on
// other threads (Quick Look, printing), hence the lock. Tests turn the cache
// off to check that the output is the same.
static NSMutableDictionary *OMFontTraitsCache = nil;
static NSLock *OMFontTraitsCacheLock = nil;
static BOOL OMFontTraitsCacheEnabled = YES;
static const NSUInteger OMFontTraitsCacheLimit = 512;

static void OMFontTraitsCacheSetUp(void)
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        OMFontTraitsCache = [[NSMutableDictionary alloc] init];
        OMFontTraitsCacheLock = [[NSLock alloc] init];
    });
}

OM_EXPORT void OMFontWithTraitsSetCacheEnabledForTesting(BOOL enabled);
void OMFontWithTraitsSetCacheEnabledForTesting(BOOL enabled)
{
    OMFontTraitsCacheSetUp();
    [OMFontTraitsCacheLock lock];
    OMFontTraitsCacheEnabled = enabled;
    [OMFontTraitsCache removeAllObjects];
    [OMFontTraitsCacheLock unlock];
}

NSFont *OMFontWithTraits(NSFont *font, NSFontTraitMask traits)
{
    if (font == nil) {
        return nil;
    }
    OMFontTraitsCacheSetUp();
    NSArray *key = [NSArray arrayWithObjects:font, [NSNumber numberWithUnsignedInteger:(NSUInteger)traits], nil];
    NSFont *cached = nil;
    BOOL enabled = NO;
    [OMFontTraitsCacheLock lock];
    enabled = OMFontTraitsCacheEnabled;
    if (enabled) {
        cached = [[[OMFontTraitsCache objectForKey:key] retain] autorelease];
    }
    [OMFontTraitsCacheLock unlock];
    if (cached != nil) {
        return cached;
    }

    NSFontManager *manager = [NSFontManager sharedFontManager];
    NSFont *converted = [manager convertFont:font toHaveTrait:traits];
    NSFont *result = converted != nil ? converted : font;
    if (enabled) {
        [OMFontTraitsCacheLock lock];
        if ([OMFontTraitsCache count] >= OMFontTraitsCacheLimit) {
            [OMFontTraitsCache removeAllObjects];
        }
        [OMFontTraitsCache setObject:result forKey:key];
        [OMFontTraitsCacheLock unlock];
    }
    return result;
}

static void OMApplyItalicFallbackIfNeeded(NSMutableDictionary *attributes, NSFont *originalFont, NSFont *resolvedFont)
{
    if (attributes == nil) {
        return;
    }

    if (resolvedFont != nil && originalFont != nil && resolvedFont != originalFont) {
        return;
    }

    if ([attributes objectForKey:NSObliquenessAttributeName] == nil) {
        [attributes setObject:[NSNumber numberWithDouble:0.2]
                       forKey:NSObliquenessAttributeName];
    }
}


void OMAppendString(NSMutableAttributedString *output,
                    NSString *string,
                    NSDictionary *attributes)
{
    if (string == nil || [string length] == 0) {
        return;
    }
    NSAttributedString *segment = [[[NSAttributedString alloc] initWithString:string
                                                                    attributes:attributes] autorelease];
    [output appendAttributedString:segment];
}

void OMAppendAttributedSegment(NSMutableAttributedString *output,
                               NSAttributedString *segment)
{
    if (segment == nil || [segment length] == 0) {
        return;
    }
    [output appendAttributedString:segment];
}

NSMutableParagraphStyle *OMParagraphStyleWithIndent(CGFloat firstIndent,
                                                    CGFloat headIndent,
                                                    CGFloat spacingAfter,
                                                    CGFloat lineSpacing,
                                                    CGFloat lineHeightMultiple,
                                                    CGFloat fontSize)
{
    NSMutableParagraphStyle *style = [[[NSMutableParagraphStyle alloc] init] autorelease];
    [style setFirstLineHeadIndent:firstIndent];
    [style setHeadIndent:headIndent];
    [style setParagraphSpacing:OMParagraphSpacingAfter(spacingAfter)];
    [style setLineSpacing:lineSpacing];
    [style setLineHeightMultiple:lineHeightMultiple];
    if (fontSize > 0.0 && lineHeightMultiple > 0.0) {
        CGFloat lineHeight = fontSize * lineHeightMultiple;
        [style setMinimumLineHeight:lineHeight];
    }
    return style;
}

// Marks the newline of a Markdown hard break while a paragraph renders.
NSString * const OMHardLineBreakAttributeName = @"OMHardLineBreak";

// GNUstep lays out only '\n' as a line break (not U+2028), so a hard break
// starts a new text paragraph. Drop the paragraph spacing at those breaks so
// the Markdown paragraph keeps its normal line rhythm.
static void OMTightenHardLineBreaks(NSMutableAttributedString *output, NSRange range)
{
    NSUInteger segmentStart = range.location;
    NSUInteger index = range.location;
    NSUInteger end = NSMaxRange(range);
    while (index < end) {
        NSRange effective;
        id marker = [output attribute:OMHardLineBreakAttributeName atIndex:index effectiveRange:&effective];
        if (marker == nil) {
            index = MIN(NSMaxRange(effective), end);
            continue;
        }
        NSParagraphStyle *style = [output attribute:NSParagraphStyleAttributeName atIndex:segmentStart effectiveRange:NULL];
        if (style != nil && [style paragraphSpacing] > 0.0) {
            NSMutableParagraphStyle *tight = [[style mutableCopy] autorelease];
            [tight setParagraphSpacing:0.0];
            [output addAttribute:NSParagraphStyleAttributeName
                           value:tight
                           range:NSMakeRange(segmentStart, index + 1 - segmentStart)];
        }
        [output removeAttribute:OMHardLineBreakAttributeName range:NSMakeRange(index, 1)];
        segmentStart = index + 1;
        index += 1;
    }
}


// GNUstep's typesetter ignores paragraph spacing and honours only minimum
// line heights, so the empty line between blocks is what spaces them. Size it
// like GitHub: 1em between blocks, 1.5em before a heading, plus the code
// background's padding next to a code block. Blank lines inside code blocks
// keep their height.
// Removes an attribute where it is set. GNUstep's -removeAttribute:range:
// rewrites every attribute run in the range, set or not, which over a whole
// long document is quadratic in its runs (#94).
static void OMRemoveAttributeWhereSet(NSMutableAttributedString *output, NSString *name)
{
    NSUInteger length = [output length];
    NSMutableArray *ranges = [NSMutableArray array];
    NSUInteger index = 0;
    while (index < length) {
        NSRange effective;
        id value = [output attribute:name atIndex:index effectiveRange:&effective];
        if (value != nil) {
            [ranges addObject:[NSValue valueWithRange:effective]];
        }
        index = NSMaxRange(effective);
    }
    for (NSValue *range in ranges) {
        [output removeAttribute:name range:[range rangeValue]];
    }
}

// Block gaps are sized blank lines (OMSizeBlockGaps). GNUstep 0.32's
// typesetter ignores paragraph spacing, but libs-gui after it (90f54cd0,
// "applies paragraph spacing after a paragraph") and AppKit honour it, so
// spacing set on a paragraph only added to the gaps, once per line in a
// code block: the Linux packages laid text out about 1.6 times looser than
// 0.32 (#245), and macOS put about a blank line between code lines (#321).
// Paragraphs get none on every platform, so all look as the gaps intend.
// It's left out where the styles are made: taking it off the finished text
// was quadratic in its attribute runs.
CGFloat OMParagraphSpacingAfter(CGFloat spacing)
{
    (void)spacing;
    return 0.0;
}

static void OMSizeBlockGaps(NSMutableAttributedString *output,
                            NSArray *codeRanges,
                            CGFloat baseSize,
                            CGFloat scale)
{
    NSString *text = [output string];
    NSUInteger length = [text length];
    if (length < 2) {
        return;
    }
    NSMutableIndexSet *code = [NSMutableIndexSet indexSet];
    for (NSValue *value in codeRanges) {
        [code addIndexesInRange:[value rangeValue]];
    }
    CGFloat codePadding = 14.0 * scale;
    NSMutableDictionary *styles = [NSMutableDictionary dictionary];
    NSUInteger index = 1;
    for (; index < length; index++) {
        if ([text characterAtIndex:index] != '\n' || [text characterAtIndex:index - 1] != '\n' ||
            [code containsIndex:index]) {
            continue;
        }
        BOOL beforeHeading = (index + 1 < length &&
                              [output attribute:OMMarkdownRendererHeadingAnchorAttributeName
                                        atIndex:index + 1
                                 effectiveRange:NULL] != nil);
        CGFloat gap = baseSize * (beforeHeading ? 1.5 : 1.0);
        if ([code containsIndex:index - 1]) {
            gap += codePadding;
        }
        if (index + 1 < length && [code containsIndex:index + 1]) {
            gap += codePadding;
        }
        gap = floor(gap + 0.5);
        NSNumber *key = [NSNumber numberWithDouble:gap];
        NSMutableParagraphStyle *style = [styles objectForKey:key];
        if (style == nil) {
            style = [[[NSMutableParagraphStyle alloc] init] autorelease];
            [style setMinimumLineHeight:gap];
            [style setMaximumLineHeight:gap];
            [styles setObject:style forKey:key];
        }
        [output addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(index, 1)];
    }
}

// Ranges recorded before the trailing newlines were trimmed, cut to the text
// that remains (a quote or code block ending the document ran past it).
static NSArray *OMRangesClampedToLength(NSArray *ranges, NSUInteger length)
{
    NSMutableArray *clamped = [NSMutableArray arrayWithCapacity:[ranges count]];
    for (NSValue *value in ranges) {
        NSRange range = [value rangeValue];
        if (range.location >= length) {
            continue;
        }
        if (NSMaxRange(range) > length) {
            range.length = length - range.location;
        }
        [clamped addObject:[NSValue valueWithRange:range]];
    }
    return clamped;
}

static NSCharacterSet *OMEmojiCharacterSet(void);

// Fonts chosen for emoji by default are colour fonts GNUstep can't draw
// (they show as "?"); draw the table's emoji with Symbola instead, where
// the text's own font lacks them (a list's task box already has one that
// draws it, so both boxes match).
static void OMApplyEmojiFont(NSMutableAttributedString *output, NSArray *codeRanges)
{
    static NSString *emojiFontName = @"Symbola";
    NSString *text = [output string];
    NSCharacterSet *emoji = OMEmojiCharacterSet();
    NSRange found = [text rangeOfCharacterFromSet:emoji];
    if (found.location == NSNotFound || [NSFont fontWithName:emojiFontName size:12.0] == nil) {
        return;
    }
    NSMutableIndexSet *code = [NSMutableIndexSet indexSet];
    for (NSValue *value in codeRanges) {
        [code addIndexesInRange:[value rangeValue]];
    }
    while (found.location != NSNotFound) {
        if (![code containsIndex:found.location]) {
            NSFont *font = [output attribute:NSFontAttributeName atIndex:found.location effectiveRange:NULL];
            BOOL covered = (found.length == 1 && font != nil &&
                            [[font coveredCharacterSet] characterIsMember:[text characterAtIndex:found.location]]);
            NSFont *emojiFont = covered ? nil : [NSFont fontWithName:emojiFontName size:(font != nil ? [font pointSize] : 14.0)];
            if (emojiFont != nil) {
                [output addAttribute:NSFontAttributeName value:emojiFont range:found];
            }
        }
        NSUInteger next = NSMaxRange(found);
        found = next < [text length]
            ? [text rangeOfCharacterFromSet:emoji options:0 range:NSMakeRange(next, [text length] - next)]
            : NSMakeRange(NSNotFound, 0);
    }
}

static void OMTrimTrailingNewlines(NSMutableAttributedString *output)
{
    while ([output length] > 0) {
        unichar ch = [[output string] characterAtIndex:[output length] - 1];
        if (ch == '\n') {
            [output deleteCharactersInRange:NSMakeRange([output length] - 1, 1)];
        } else {
            break;
        }
    }
}


static void OMRenderBlocks(cmark_node *node,
                           OMTheme *theme,
                           NSMutableAttributedString *output,
                           NSMutableDictionary *attributes,
                           NSMutableArray *codeRanges,
                           NSMutableArray *blockquoteRanges,
                           NSMutableArray *listStack,
                           NSUInteger quoteLevel,
                           CGFloat scale,
                           CGFloat layoutWidth,
                           const OMRenderContext *renderContext);


// The user data of the links back from a note to its references, which
// OMPrepareFootnotes adds: not part of the note's Markdown.
static char OMFootnoteBackLinkMarker;

static BOOL OMMarksStructure(const OMRenderContext *renderContext)
{
    return renderContext != NULL && renderContext->marksMarkdownStructure;
}

static NSString *OMFootnoteLabel(cmark_node *definition);

// 0, 1, 0 ... for consecutive quotes or blocks in a render: what tells
// neighbours apart, the values being equal by content.
static NSUInteger OMNextStructureParity(NSString *counter, const OMRenderContext *renderContext)
{
    NSUInteger count = [[renderContext->structureContainers objectForKey:counter] unsignedIntegerValue];
    [renderContext->structureContainers setObject:[NSNumber numberWithUnsignedInteger:count + 1] forKey:counter];
    return count % 2;
}

// The quote, list item or footnote a node is, once per node per render.
static OMMarkdownContainer *OMStructureContainerForNode(cmark_node *node, const OMRenderContext *renderContext)
{
    NSValue *key = [NSValue valueWithPointer:node];
    OMMarkdownContainer *container = [renderContext->structureContainers objectForKey:key];
    if (container != nil) {
        return container;
    }
    cmark_node_type type = cmark_node_get_type(node);
    if (type == CMARK_NODE_BLOCK_QUOTE) {
        container = [[[OMMarkdownContainer alloc] init] autorelease];
        container->kind = OMMarkdownContainerQuote;
        container->parity = OMNextStructureParity(@"quotes", renderContext);
    } else if (type == CMARK_NODE_ITEM) {
        container = [[[OMMarkdownContainer alloc] init] autorelease];
        container->kind = OMMarkdownContainerListItem;
        cmark_node *list = cmark_node_parent(node);
        container->ordered = (list != NULL && cmark_node_get_list_type(list) == CMARK_ORDERED_LIST);
        container->delimiter = (list != NULL && cmark_node_get_list_delim(list) == CMARK_PAREN_DELIM) ? ')' : '.';
        container->tight = (list != NULL && cmark_node_get_list_tight(list)) ? YES : NO;
        NSInteger index = 0;
        cmark_node *previous = cmark_node_previous(node);
        for (; previous != NULL; previous = cmark_node_previous(previous)) {
            index += 1;
        }
        container->number = (list != NULL ? cmark_node_get_list_start(list) : 1) + index;
        container->parity = (NSUInteger)(index % 2);
        if (OMGFMNodeIsTaskItem(node)) {
            container->task = cmark_gfm_extensions_get_tasklist_item_checked(node)
                ? OMMarkdownTaskChecked : OMMarkdownTaskUnchecked;
        }
    } else if (type == CMARK_NODE_FOOTNOTE_DEFINITION) {
        container = [[[OMMarkdownContainer alloc] init] autorelease];
        container->kind = OMMarkdownContainerFootnote;
        NSString *label = OMFootnoteLabel(node);
        container->label = [(label != nil ? label : @"") copy];
    } else {
        return nil;
    }
    [renderContext->structureContainers setObject:container forKey:key];
    return container;
}

// Records that the output from start on is one leaf block (a paragraph, a
// heading ...), inside the containers its node is in.
static void OMMarkLeafBlock(cmark_node *node,
                            OMMarkdownBlockKind kind,
                            NSUInteger start,
                            NSMutableAttributedString *output,
                            const OMRenderContext *renderContext)
{
    if (!OMMarksStructure(renderContext) || [output length] <= start) {
        return;
    }
    OMMarkdownBlock *block = [[[OMMarkdownBlock alloc] init] autorelease];
    block->kind = kind;
    block->parity = OMNextStructureParity(@"blocks", renderContext);
    if (kind == OMMarkdownBlockHeading) {
        block->headingLevel = cmark_node_get_heading_level(node);
    } else if (kind == OMMarkdownBlockCode) {
        const char *info = cmark_node_get_fence_info(node);
        if (info != NULL && info[0] != '\0') {
            block->info = [[NSString alloc] initWithUTF8String:info];
        }
    } else if (kind == OMMarkdownBlockHTML) {
        const char *literal = cmark_node_get_literal(node);
        if (literal != NULL) {
            block->literal = [[NSString alloc] initWithUTF8String:literal];
        }
    }
    NSMutableArray *containers = [NSMutableArray array];
    cmark_node *parent = cmark_node_parent(node);
    for (; parent != NULL; parent = cmark_node_parent(parent)) {
        OMMarkdownContainer *container = OMStructureContainerForNode(parent, renderContext);
        if (container != nil) {
            [containers insertObject:container atIndex:0];
        }
    }
    block->containers = [containers copy];
    OMStructureMarkBlock(output, NSMakeRange(start, [output length] - start), block);
}

static NSMutableDictionary *OMListContext(NSMutableArray *listStack)
{
    return [listStack count] > 0 ? [listStack lastObject] : nil;
}

BOOL OMIsTightList(NSMutableArray *listStack)
{
    NSMutableDictionary *list = OMListContext(listStack);
    if (list == nil) {
        return NO;
    }
    return [[list objectForKey:@"tight"] boolValue];
}

// Circle and square bullets and task boxes aren't in every body font (a
// real Helvetica has none of them), and where the text system finds no
// fallback they drew as "?". A marker character the font lacks is drawn in
// a font that has it. The names are PostScript names, which is what
// +fontWithName: looks up ("Segoe UI Symbol" finds nothing on Windows).
static NSFont *OMListMarkerFallbackFont(unichar character, CGFloat size)
{
    static NSArray *candidates = nil;
    if (candidates == nil) {
#if !defined(GNUSTEP)
        // Apple Symbols covers both task boxes on macOS (#376).
        candidates = [[NSArray alloc] initWithObjects:@"AppleSymbols", @"DejaVuSans", @"SegoeUISymbol", @"FreeSans", nil];
#else
        candidates = [[NSArray alloc] initWithObjects:@"DejaVuSans", @"SegoeUISymbol", @"FreeSans", nil];
#endif
    }
    NSUInteger index = 0;
    for (index = 0; index <= [candidates count]; index++) {
        NSFont *font = (index < [candidates count])
            ? [NSFont fontWithName:[candidates objectAtIndex:index] size:size]
            : [NSFont systemFontOfSize:size];
        if (font != nil && [[font coveredCharacterSet] characterIsMember:character]) {
            return font;
        }
    }
    return nil;
}

static void OMAppendListMarker(NSMutableAttributedString *output,
                               NSString *marker,
                               NSDictionary *attributes)
{
    NSUInteger start = [output length];
    OMAppendString(output, marker, attributes);
    NSFont *font = [attributes objectForKey:NSFontAttributeName];
    NSCharacterSet *covered = [font coveredCharacterSet];
    if (font == nil || covered == nil) {
        return;
    }
    // The two task boxes come from one font, or they differ in size.
    BOOL boxesCovered = [covered characterIsMember:0x2610] && [covered characterIsMember:0x2611];
    NSUInteger index = 0;
    for (index = 0; index < [marker length]; index++) {
        unichar character = [marker characterAtIndex:index];
        BOOL box = (character == 0x2610 || character == 0x2611);
        if (character < 0x80 || (box ? boxesCovered : [covered characterIsMember:character])) {
            continue;
        }
        NSFont *fallback = OMListMarkerFallbackFont(character, [font pointSize]);
        if (fallback != nil) {
            [output addAttribute:NSFontAttributeName value:fallback range:NSMakeRange(start + index, 1)];
        }
    }
}

#if defined(GNUSTEP)
// GNUstep doesn't fall back per glyph either, so a character of the text
// the body font lacks (the footnote back-link's U+21A9 in Segoe UI and
// Tahoma, #252) drew as "?". Each one from start on is drawn in the list
// markers' fallback font, slanted where the text is. macOS falls back by
// itself.
static void OMApplyTextFallbackFonts(NSMutableAttributedString *output, NSUInteger start)
{
    // Where there's Symbola, emoji are OMApplyEmojiFont's: it draws them
    // all in that one font. Without it (Windows) they fall back here.
    // Characters no fallback font has are remembered, so a long text in a
    // script none of them covers costs one lookup per character.
    static BOOL looked = NO;
    static NSCharacterSet *emoji = nil;
    static NSMutableIndexSet *unavailable = nil;
    if (!looked) {
        looked = YES;
        emoji = [NSFont fontWithName:@"Symbola" size:12.0] != nil ? [OMEmojiCharacterSet() retain] : nil;
        unavailable = [[NSMutableIndexSet alloc] init];
    }
    NSString *string = [output string];
    NSUInteger length = [output length];
    NSUInteger index = start;
    while (index < length) {
        NSRange run;
        NSFont *font = [output attribute:NSFontAttributeName atIndex:index effectiveRange:&run];
        NSUInteger end = MIN(NSMaxRange(run), length);
        NSCharacterSet *covered = nil;
        BOOL italic = NO;
        // A run of one script mostly needs one font.
        NSFont *last = nil;
        for (; font != nil && index < end; index++) {
            unichar character = [string characterAtIndex:index];
            if (character < 0x80 || (character >= 0xD800 && character <= 0xDFFF)
                || character == NSAttachmentCharacter || [emoji characterIsMember:character]
                || [unavailable containsIndex:character]) {
                continue;
            }
            if (covered == nil) {
                covered = [font coveredCharacterSet];
                italic = ([[NSFontManager sharedFontManager] traitsOfFont:font] & NSItalicFontMask) != 0;
                if (covered == nil) {
                    break;
                }
            }
            if ([covered characterIsMember:character]) {
                continue;
            }
            NSFont *fallback = nil;
            if (last != nil && [[last coveredCharacterSet] characterIsMember:character]) {
                fallback = last;
            } else {
                fallback = OMListMarkerFallbackFont(character, [font pointSize]);
                if (fallback != nil && italic) {
                    NSFont *slanted = OMFontWithTraits(fallback, NSItalicFontMask);
                    if ([[slanted coveredCharacterSet] characterIsMember:character]) {
                        fallback = slanted;
                    }
                }
            }
            if (fallback == nil) {
                [unavailable addIndex:character];
                continue;
            }
            last = fallback;
            [output addAttribute:NSFontAttributeName value:fallback range:NSMakeRange(index, 1)];
        }
        index = end;
    }
}
#endif

static NSString *OMListPrefix(NSMutableArray *listStack)
{
    NSMutableDictionary *list = OMListContext(listStack);
    if (list == nil) {
        return @"";
    }

    cmark_list_type type = (cmark_list_type)[[list objectForKey:@"type"] intValue];
    if (type == CMARK_BULLET_LIST) {
        // Disc, circle, then square with nesting, as GitHub does.
        NSUInteger depth = [listStack count];
        return depth <= 1 ? @"\u2022 " : (depth == 2 ? @"\u25E6 " : @"\u25AA ");
    }

    NSNumber *index = [list objectForKey:@"index"];
    if (index == nil) {
        return @"1. ";
    }
    return [NSString stringWithFormat:@"%@. ", index];
}

static void OMIncrementListIndex(NSMutableArray *listStack)
{
    NSMutableDictionary *list = OMListContext(listStack);
    if (list == nil) {
        return;
    }
    NSNumber *index = [list objectForKey:@"index"];
    if (index == nil) {
        return;
    }
    [list setObject:[NSNumber numberWithInteger:[index integerValue] + 1] forKey:@"index"];
}

static NSDictionary *OMHeadingAttributes(OMTheme *theme, NSUInteger level, CGFloat scale)
{
    // GitHub's heading sizes, relative to body text.
    static const CGFloat scales[6] = { 2.0, 1.5, 1.25, 1.0, 0.875, 0.85 };
    CGFloat baseSize = theme.baseFont != nil ? [theme.baseFont pointSize] : 14.0;
    NSUInteger idx = level > 0 ? level - 1 : 0;
    if (idx > 5) {
        idx = 5;
    }
    return [theme headingAttributesForSize:(baseSize * scales[idx] * scale)];
}

// For HTML headings (OMMarkdownRendererHTML.m).
NSDictionary *OMHeadingAttributesForLevel(OMTheme *theme, NSUInteger level, CGFloat scale)
{
    return OMHeadingAttributes(theme, level, scale);
}

// A horizontal rule drawn as a line, replacing rows of box-drawing glyphs
// (which reflowed badly and were copied as text).
@interface OMRuleAttachmentCell : NSTextAttachmentCell
{
    NSColor *_color;
    NSSize _size;
    CGFloat _thickness;
}
- (instancetype)initWithColor:(NSColor *)color width:(CGFloat)width thickness:(CGFloat)thickness height:(CGFloat)height;
@end

@implementation OMRuleAttachmentCell

- (instancetype)initWithColor:(NSColor *)color width:(CGFloat)width thickness:(CGFloat)thickness height:(CGFloat)height
{
    self = [super initTextCell:@""];
    if (self != nil) {
        _color = [(color != nil ? color : [NSColor lightGrayColor]) retain];
        _thickness = MAX(1.0, thickness);
        _size = NSMakeSize(MAX(1.0, width), MAX(_thickness, height));
    }
    return self;
}

- (void)dealloc
{
    [_color release];
    [super dealloc];
}

- (NSSize)cellSize
{
    return _size;
}

// Rules drawn alike are equal, so the viewer can tell an unchanged rule in
// a new render from a changed one.
- (BOOL)isEqual:(id)object
{
    if (object == self) {
        return YES;
    }
    if (![object isKindOfClass:[OMRuleAttachmentCell class]]) {
        return NO;
    }
    OMRuleAttachmentCell *other = (OMRuleAttachmentCell *)object;
    return NSEqualSizes(_size, other->_size) && _thickness == other->_thickness &&
           [_color isEqual:other->_color];
}

- (NSUInteger)hash
{
    return (NSUInteger)_size.width ^ ((NSUInteger)_size.height << 16) ^ [_color hash];
}

- (NSPoint)cellBaselineOffset
{
    return NSZeroPoint;
}

- (void)drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView
{
    NSRect line = NSMakeRect(NSMinX(cellFrame),
                             floor(NSMidY(cellFrame) - _thickness * 0.5),
                             NSWidth(cellFrame),
                             _thickness);
    [_color set];
    NSRectFill(line);
}

- (void)drawWithFrame:(NSRect)cellFrame
               inView:(NSView *)controlView
       characterIndex:(NSUInteger)charIndex
{
    [self drawWithFrame:cellFrame inView:controlView];
}

- (void)drawWithFrame:(NSRect)cellFrame
               inView:(NSView *)controlView
       characterIndex:(NSUInteger)charIndex
        layoutManager:(NSLayoutManager *)layoutManager
{
    [self drawWithFrame:cellFrame inView:controlView];
}

@end

// Appends a rule paragraph: one attachment line, thickness tall plus padding.
static void OMAppendRule(NSMutableAttributedString *output,
                         NSDictionary *attributes,
                         NSColor *color,
                         CGFloat width,
                         CGFloat thickness,
                         CGFloat indent,
                         CGFloat spacingAfter)
{
    if (width <= 0.0) {
        width = 400.0;
    }
    CGFloat height = thickness + 2.0;
    OMRuleAttachmentCell *cell = [[[OMRuleAttachmentCell alloc] initWithColor:color
                                                                       width:width
                                                                   thickness:thickness
                                                                      height:height] autorelease];
    NSTextAttachment *attachment = [[[NSTextAttachment alloc] initWithFileWrapper:nil] autorelease];
    [attachment setAttachmentCell:cell];
    [cell setAttachment:attachment];

    NSMutableDictionary *ruleAttrs = [NSMutableDictionary dictionaryWithDictionary:attributes];
    NSMutableParagraphStyle *style = [[[NSMutableParagraphStyle alloc] init] autorelease];
    [style setFirstLineHeadIndent:indent];
    [style setHeadIndent:indent];
    [style setMinimumLineHeight:height];
    [style setMaximumLineHeight:height];
    [style setParagraphSpacing:OMParagraphSpacingAfter(spacingAfter)];
    [ruleAttrs setObject:style forKey:NSParagraphStyleAttributeName];
    [ruleAttrs setObject:[NSFont systemFontOfSize:1.0] forKey:NSFontAttributeName];
    [ruleAttrs setObject:attachment forKey:NSAttachmentAttributeName];
    unichar attachmentCharacter = NSAttachmentCharacter;
    OMAppendString(output, [NSString stringWithCharacters:&attachmentCharacter length:1], ruleAttrs);
    [ruleAttrs removeObjectForKey:NSAttachmentAttributeName];
    OMAppendString(output, @"\n", ruleAttrs);
}


void OMAppendInlineTextFromNode(cmark_node *node, NSMutableString *buffer)
{
    if (node == NULL || buffer == nil) {
        return;
    }

    cmark_node *child = cmark_node_first_child(node);
    while (child != NULL) {
        cmark_node_type type = cmark_node_get_type(child);
        switch (type) {
            case CMARK_NODE_TEXT:
            case CMARK_NODE_CODE:
            case CMARK_NODE_HTML_INLINE:
            case CMARK_NODE_CUSTOM_INLINE: {
                const char *literal = cmark_node_get_literal(child);
                if (literal != NULL) {
                    NSString *text = [NSString stringWithUTF8String:literal];
                    if (text != nil) {
                        [buffer appendString:text];
                    }
                }
                break;
            }
            case CMARK_NODE_SOFTBREAK:
            case CMARK_NODE_LINEBREAK:
                [buffer appendString:@" "];
                break;
            default:
                OMAppendInlineTextFromNode(child, buffer);
                break;
        }
        child = cmark_node_next(child);
    }
}

NSString *OMInlinePlainText(cmark_node *node)
{
    NSMutableString *buffer = [NSMutableString string];
    OMAppendInlineTextFromNode(node, buffer);
    return [buffer stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

BOOL OMMarkerIsEscaped(NSString *text, NSUInteger location)
{
    if (text == nil || [text length] == 0 || location == 0 || location > [text length]) {
        return NO;
    }

    NSUInteger backslashCount = 0;
    NSInteger index = (NSInteger)location - 1;
    while (index >= 0) {
        if ([text characterAtIndex:(NSUInteger)index] != '\\') {
            break;
        }
        backslashCount += 1;
        index -= 1;
    }
    return (backslashCount % 2) == 1;
}


static void OMAppendHTMLLiteral(const char *literal,
                                NSMutableAttributedString *output,
                                NSMutableDictionary *attributes,
                                BOOL blockNode,
                                OMTheme *theme,
                                CGFloat scale,
                                const OMRenderContext *renderContext)
{
    NSString *html = literal != NULL ? [NSString stringWithUTF8String:literal] : @"";
    if (html == nil || [html length] == 0) {
        return;
    }

    // Strike tags are applied under every HTML policy: GFM "~~" reaches cmark
    // as <del> through OMNormalizeGFMStrikethroughMarkdown.
    NSString *trimmed = [html stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *lower = [trimmed lowercaseString];
    if (!blockNode && ([lower isEqualToString:@"<del>"] ||
        [lower isEqualToString:@"<s>"] ||
        [lower isEqualToString:@"<strike>"])) {
        [attributes setObject:[NSNumber numberWithInteger:NSUnderlineStyleSingle]
                       forKey:NSStrikethroughStyleAttributeName];
        return;
    }
    if (!blockNode && ([lower isEqualToString:@"</del>"] ||
        [lower isEqualToString:@"</s>"] ||
        [lower isEqualToString:@"</strike>"])) {
        [attributes removeObjectForKey:NSStrikethroughStyleAttributeName];
        return;
    }

    OMMarkdownHTMLPolicy policy = OMHTMLPolicyForBlockNode(renderContext, blockNode);
    if (policy == OMMarkdownHTMLPolicyIgnore) {
        return;
    }
    if (policy == OMMarkdownHTMLPolicyRenderSafeSubset) {
        if (blockNode) {
            OMAppendSafeBlockHTML(html, output, attributes, theme, scale, renderContext);
        } else {
            OMAppendSafeInlineHTML(html, output, attributes, theme, scale, renderContext);
        }
        return;
    }

    OMAppendString(output, html, attributes);
    if (blockNode) {
        OMAppendString(output, @"\n\n", attributes);
    }
}


static NSDictionary *OMEmojiShortcodeTable(void)
{
    static NSDictionary *table = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary *built = [NSMutableDictionary dictionary];
        size_t index = 0;
#if !defined(GNUSTEP)
        // macOS draws every emoji, so every GitHub shortcode becomes one.
        for (; index < sizeof(OMEmojiShortcodesAll) / sizeof(OMEmojiShortcodesAll[0]); index++) {
            [built setObject:[NSString stringWithUTF8String:OMEmojiShortcodesAll[index].emoji]
                      forKey:[NSString stringWithUTF8String:OMEmojiShortcodesAll[index].name]];
        }
#else
        for (; index < sizeof(OMEmojiShortcodes) / sizeof(OMEmojiShortcodes[0]); index++) {
            unichar character = OMEmojiShortcodes[index].character;
            [built setObject:[NSString stringWithCharacters:&character length:1]
                      forKey:[NSString stringWithUTF8String:OMEmojiShortcodes[index].name]];
        }
#endif
        table = [built copy];
    });
    return table;
}

// The emoji characters the shortcode table can produce.
static NSCharacterSet *OMEmojiCharacterSet(void)
{
    static NSCharacterSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *built = [[NSMutableCharacterSet alloc] init];
        size_t index = 0;
        for (; index < sizeof(OMEmojiShortcodes) / sizeof(OMEmojiShortcodes[0]); index++) {
            [built addCharactersInRange:NSMakeRange(OMEmojiShortcodes[index].character, 1)];
        }
        set = built;
    });
    return set;
}

// ":name:" -> emoji, for GitHub shortcodes in the table; others stay as typed.
static NSString *OMStringByReplacingEmojiShortcodes(NSString *text)
{
    if (text == nil || [text rangeOfString:@":"].location == NSNotFound) {
        return text;
    }
    NSDictionary *table = OMEmojiShortcodeTable();
    NSMutableString *result = nil;
    NSUInteger length = [text length];
    NSUInteger copied = 0;
    NSUInteger index = 0;
    while (index < length) {
        if ([text characterAtIndex:index] != ':') {
            index += 1;
            continue;
        }
        NSUInteger end = index + 1;
        while (end < length && end - index <= 48) {
            unichar ch = [text characterAtIndex:end];
            BOOL nameCharacter = (ch < 128 && (isalnum((int)ch) || ch == '_' || ch == '+' || ch == '-'));
            if (!nameCharacter) {
                break;
            }
            end += 1;
        }
        if (end < length && [text characterAtIndex:end] == ':' && end > index + 1) {
            NSString *emoji = [table objectForKey:[text substringWithRange:NSMakeRange(index + 1, end - index - 1)]];
            if (emoji != nil) {
                if (result == nil) {
                    result = [NSMutableString stringWithCapacity:length];
                }
                [result appendString:[text substringWithRange:NSMakeRange(copied, index - copied)]];
                [result appendString:emoji];
                copied = end + 1;
                index = end + 1;
                continue;
            }
        }
        index += 1;
    }
    if (result == nil) {
        return text;
    }
    [result appendString:[text substringFromIndex:copied]];
    return result;
}

// A link's text that is (part of) its own address, as in autolinks and
// <url>: shown as typed, so "https://x.org/a:b:c" keeps its ":b:".
static BOOL OMTextNodeIsLinkAddress(cmark_node *textNode, NSString *text)
{
    cmark_node *parent = cmark_node_parent(textNode);
    if (parent == NULL || cmark_node_get_type(parent) != CMARK_NODE_LINK || [text length] == 0) {
        return NO;
    }
    const char *url = cmark_node_get_url(parent);
    NSString *urlString = url != NULL ? [NSString stringWithUTF8String:url] : nil;
    return urlString != nil && [urlString rangeOfString:text].location != NSNotFound;
}

static void OMAppendTextWithMathSpans(NSString *text,
                                      OMTheme *theme,
                                      NSMutableAttributedString *output,
                                      NSMutableDictionary *attributes,
                                      CGFloat scale,
                                      const OMRenderContext *renderContext)
{
    if (text == nil || [text length] == 0) {
        return;
    }
    if (!OMShouldParseMathSpans(renderContext)) {
        OMAppendString(output, OMStringByReplacingEmojiShortcodes(text), attributes);
        return;
    }

    NSUInteger length = [text length];
    NSUInteger cursor = 0;
    while (cursor < length) {
        NSUInteger dollarLocation = NSNotFound;
        for (NSUInteger i = cursor; i < length; i++) {
            if ([text characterAtIndex:i] == '$' && !OMDollarIsEscaped(text, i)) {
                dollarLocation = i;
                break;
            }
        }

        if (dollarLocation == NSNotFound) {
            OMAppendString(output, OMStringByReplacingEmojiShortcodes([text substringWithRange:NSMakeRange(cursor, length - cursor)]), attributes);
            break;
        }

        if (dollarLocation > cursor) {
            OMAppendString(output, OMStringByReplacingEmojiShortcodes([text substringWithRange:NSMakeRange(cursor, dollarLocation - cursor)]), attributes);
        }

        BOOL renderedMath = NO;
        BOOL isDisplayStart = (dollarLocation + 1 < length &&
                               [text characterAtIndex:dollarLocation + 1] == '$');

        if (isDisplayStart) {
            NSUInteger contentStart = dollarLocation + 2;
            NSUInteger i = contentStart;
            while (i + 1 < length) {
                if ([text characterAtIndex:i] == '$' &&
                    [text characterAtIndex:i + 1] == '$' &&
                    !OMDollarIsEscaped(text, i)) {
                    if (i > contentStart) {
                        NSString *formula = [text substringWithRange:NSMakeRange(contentStart, i - contentStart)];
                        formula = OMRawMathFormula(formula, YES, renderContext);
                        OMAppendDisplayMathFormula(formula,
                                                   theme,
                                                   output,
                                                   attributes,
                                                   scale,
                                                   renderContext);
                        renderedMath = YES;
                        cursor = i + 2;
                    }
                    break;
                }
                i += 1;
            }
        } else if (dollarLocation + 1 < length &&
                   !OMCharacterIsWhitespaceOrNewline([text characterAtIndex:dollarLocation + 1])) {
            NSUInteger i = dollarLocation + 1;
            while (i < length) {
                if ([text characterAtIndex:i] == '$' && !OMDollarIsEscaped(text, i)) {
                    BOOL precededByWhitespace = (i == 0) ? YES : OMCharacterIsWhitespaceOrNewline([text characterAtIndex:i - 1]);
                    BOOL followedByDigit = (i + 1 < length) ? OMCharacterIsDigit([text characterAtIndex:i + 1]) : NO;
                    BOOL adjacentToDollar = (i > 0 && [text characterAtIndex:i - 1] == '$') ||
                                            (i + 1 < length && [text characterAtIndex:i + 1] == '$');
                    if (!precededByWhitespace && !followedByDigit && !adjacentToDollar) {
                        NSString *formula = [text substringWithRange:NSMakeRange(dollarLocation + 1, i - (dollarLocation + 1))];
                        formula = OMRawMathFormula(formula, NO, renderContext);
                        if ([formula length] > 0) {
                            NSAttributedString *attachment = OMMathAttachmentAttributedString(formula,
                                                                                               theme,
                                                                                               attributes,
                                                                                               scale,
                                                                                               NO,
                                                                                               renderContext);
                            if (attachment != nil) {
                                NSUInteger objectStart = [output length];
                                OMAppendAttributedSegment(output, attachment);
                                OMTagAppendedObject(output,
                                                    objectStart,
                                                    OMRenderedObjectKindInlineMath,
                                                    formula,
                                                    [NSString stringWithFormat:@"$%@$", formula]);
                            } else {
                                NSDictionary *mathAttrs = OMMathAttributes(theme, attributes, scale, NO);
                                if (OMMarksStructure(renderContext)) {
                                    NSMutableDictionary *marked = [[mathAttrs mutableCopy] autorelease];
                                    OMStructureSetVerbatim(marked, [text substringWithRange:NSMakeRange(dollarLocation, i + 1 - dollarLocation)], OMNextStructureParity(@"verbatims", renderContext));
                                    mathAttrs = marked;
                                }
                                OMAppendMathText(output, OMReadableMathFallbackString(formula), mathAttrs);
                            }
                            renderedMath = YES;
                            cursor = i + 1;
                        }
                        break;
                    }
                }
                i += 1;
            }
        }

        if (!renderedMath) {
            OMAppendString(output, @"$", attributes);
            cursor = dollarLocation + 1;
        }
    }
}


static NSString *OMUniqueHeadingSlug(NSString *title, NSMutableDictionary *counts);
static void OMPrepareFootnotes(cmark_node *document);

// The blocks the viewer's preview sync anchors (OMDPreviewSync.m), described
// the way it describes them: by the same rules, from a tree parsed the same
// way, so the descriptors are equal (#346).
static void OMCollectSourceBlockDescriptors(cmark_node *node,
                                            OMBlockSignatureIndex *signatures,
                                            NSMutableArray *descriptors)
{
    for (; node != NULL; node = cmark_node_next(node)) {
        cmark_node_type type = cmark_node_get_type(node);
        BOOL anchored = OMGFMNodeIsTable(node) || type == CMARK_NODE_FOOTNOTE_DEFINITION;
        switch (type) {
            case CMARK_NODE_PARAGRAPH:
            case CMARK_NODE_HEADING:
            case CMARK_NODE_CODE_BLOCK:
            case CMARK_NODE_THEMATIC_BREAK:
            case CMARK_NODE_BLOCK_QUOTE:
            case CMARK_NODE_LIST:
            case CMARK_NODE_ITEM:
                anchored = YES;
                break;
            default:
                break;
        }
        NSUInteger startLine = 0;
        NSUInteger endLine = 0;
        if (anchored && OMNodeLineBounds(node, &startLine, &endLine)) {
            NSString *blockID = [signatures blockIDForNodeType:(int)type startLine:startLine endLine:endLine];
            NSMutableDictionary *descriptor = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                                               [NSNumber numberWithInteger:(NSInteger)startLine], OMMarkdownRendererAnchorSourceStartLineKey,
                                               [NSNumber numberWithInteger:(NSInteger)endLine], OMMarkdownRendererAnchorSourceEndLineKey,
                                               nil];
            if (blockID != nil && [blockID length] > 0) {
                [descriptor setObject:blockID forKey:OMMarkdownRendererAnchorBlockIDKey];
            }
            [descriptors addObject:descriptor];
        }
        OMCollectSourceBlockDescriptors(cmark_node_first_child(node), signatures, descriptors);
    }
}

@interface OMMarkdownRenderer ()
@property (nonatomic, retain) NSArray *codeBlockRanges;
@property (nonatomic, retain) NSArray *blockquoteRanges;
@property (nonatomic, retain) NSArray *blockAnchors;
@property (nonatomic, retain) NSArray *diagramBlocks;
@property (nonatomic, retain) NSArray *headings;
@property (nonatomic, retain) NSArray *taskItems;
@property (nonatomic, retain) NSArray *sourceBlockDescriptors;
- (NSAttributedString *)om_attributedStringFromMarkdown:(NSString *)markdown;
@end

@interface OMMainThreadBlock : NSObject
{
    void (^_block)(void);
}
- (instancetype)initWithBlock:(void (^)(void))block;
- (void)run;
@end

@implementation OMMainThreadBlock

- (instancetype)initWithBlock:(void (^)(void))block
{
    self = [super init];
    if (self != nil) {
        _block = [block copy];
    }
    return self;
}

- (void)dealloc
{
    [_block release];
    [super dealloc];
}

- (void)run
{
    _block();
}

@end

void OMPerformOnMainThread(void (^block)(void))
{
    if (block == nil) {
        return;
    }
    OMMainThreadBlock *runner = [[OMMainThreadBlock alloc] initWithBlock:block];
    [runner performSelectorOnMainThread:@selector(run) withObject:nil waitUntilDone:NO];
    [runner release];
}

@implementation OMMarkdownRenderer

+ (NSString *)anchorSlugForHeadingTitle:(NSString *)title
{
    return OMHeadingAnchorSlug(title);
}

+ (void)invalidateCachedMathForFormula:(NSString *)formula
{
    if ([formula length] == 0) {
        return;
    }
    NSMutableDictionary *generations = OMMathFormulaGenerations();
    @synchronized (generations) {
        NSUInteger next = [[generations objectForKey:formula] unsignedIntegerValue] + 1;
        [generations setObject:[NSNumber numberWithUnsignedInteger:next] forKey:formula];
    }
}

+ (NSArray *)headingsInMarkdown:(NSString *)markdown
{
    NSMutableArray *headings = [NSMutableArray array];
    NSString *markdownForParsing = OMMarkdownByBlankingFrontMatter(markdown);
    NSData *data = [(markdownForParsing != nil ? markdownForParsing : markdown) dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        return headings;
    }
    cmark_node *document = OMGFMParseDocument([data bytes], [data length], CMARK_OPT_DEFAULT);
    if (document == NULL) {
        return headings;
    }
    // In the order the render meets them.
    OMPrepareFootnotes(document);
    NSMutableDictionary *slugCounts = [NSMutableDictionary dictionary];
    cmark_iter *iter = cmark_iter_new(document);
    cmark_event_type event;
    while ((event = cmark_iter_next(iter)) != CMARK_EVENT_DONE) {
        cmark_node *node = cmark_iter_get_node(iter);
        if (event != CMARK_EVENT_ENTER || cmark_node_get_type(node) != CMARK_NODE_HEADING) {
            continue;
        }
        NSString *title = OMInlinePlainText(node);
        [headings addObject:[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithInt:cmark_node_get_heading_level(node)], OMMarkdownRendererHeadingLevelKey,
            (title != nil ? title : @""), OMMarkdownRendererHeadingTitleKey,
            OMUniqueHeadingSlug(title, slugCounts), OMMarkdownRendererHeadingAnchorKey,
            [NSValue valueWithRange:NSMakeRange(NSNotFound, 0)], OMMarkdownRendererHeadingRangeKey,
            [NSNumber numberWithInt:cmark_node_get_start_line(node)], OMMarkdownRendererHeadingSourceLineKey,
            nil]];
    }
    cmark_iter_free(iter);
    cmark_node_free(document);
    return headings;
}

+ (NSArray *)localImageURLsInMarkdown:(NSString *)markdown baseURL:(NSURL *)baseURL
{
    NSData *data = [markdown dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        return [NSArray array];
    }
    cmark_node *document = OMGFMParseDocument([data bytes], [data length], CMARK_OPT_DEFAULT);
    if (document == NULL) {
        return [NSArray array];
    }
    OMMarkdownParsingOptions *options = [[[OMMarkdownParsingOptions alloc] init] autorelease];
    [options setBaseURL:baseURL];
    OMRenderContext context = {0};
    context.parsingOptions = options;
    NSMutableArray *urls = [NSMutableArray array];
    cmark_iter *iter = cmark_iter_new(document);
    cmark_event_type event;
    while ((event = cmark_iter_next(iter)) != CMARK_EVENT_DONE) {
        cmark_node *node = cmark_iter_get_node(iter);
        if (event != CMARK_EVENT_ENTER || cmark_node_get_type(node) != CMARK_NODE_IMAGE) {
            continue;
        }
        const char *literal = cmark_node_get_url(node);
        NSURL *url = OMResolvedImageURL(literal ? [NSString stringWithUTF8String:literal] : nil, &context);
        if ([url isFileURL] && ![urls containsObject:url]) {
            [urls addObject:url];
        }
    }
    cmark_iter_free(iter);
    cmark_node_free(document);
    return urls;
}

@synthesize zoomScale = _zoomScale;
@synthesize layoutWidth = _layoutWidth;
@synthesize allowTableHorizontalOverflow = _allowTableHorizontalOverflow;
@synthesize asynchronousMathGenerationEnabled = _asynchronousMathGenerationEnabled;
@synthesize parsingOptions = _parsingOptions;
@synthesize codeBlockRanges = _codeBlockRanges;
@synthesize blockquoteRanges = _blockquoteRanges;
@synthesize blockAnchors = _blockAnchors;

- (instancetype)init
{
    return [self initWithTheme:[OMTheme defaultTheme]
                parsingOptions:[OMMarkdownParsingOptions defaultOptions]];
}

- (instancetype)initWithTheme:(OMTheme *)theme
{
    return [self initWithTheme:theme
                parsingOptions:[OMMarkdownParsingOptions defaultOptions]];
}

- (instancetype)initWithTheme:(OMTheme *)theme parsingOptions:(OMMarkdownParsingOptions *)parsingOptions
{
    self = [super init];
    if (self) {
        NSRecursiveLock *lock = OMAppKitGlobalLock();
        [lock lock];
        if (theme == nil) {
            theme = [OMTheme defaultTheme];
        }
        if (parsingOptions == nil) {
            parsingOptions = [OMMarkdownParsingOptions defaultOptions];
        }
        [lock unlock];
        _theme = [theme retain];
        _parsingOptions = [parsingOptions copy];
        _zoomScale = 1.0;
        _layoutWidth = 0.0;
        _allowTableHorizontalOverflow = NO;
        _asynchronousMathGenerationEnabled = NO;
    }
    return self;
}

- (void)dealloc
{
    [_codeBlockRanges release];
    [_blockquoteRanges release];
    [_blockAnchors release];
    [_diagramBlocks release];
    [_headings release];
    [_taskItems release];
    [_sourceBlockDescriptors release];
    [_parsingOptions release];
    [_theme release];
    [super dealloc];
}

- (void)setParsingOptions:(OMMarkdownParsingOptions *)parsingOptions
{
    OMMarkdownParsingOptions *resolved = parsingOptions;
    if (resolved == nil) {
        resolved = [OMMarkdownParsingOptions defaultOptions];
    }
    if (_parsingOptions == resolved) {
        return;
    }
    [_parsingOptions release];
    _parsingOptions = [resolved copy];
}

- (NSAttributedString *)attributedStringFromMarkdown:(NSString *)markdown
{
    NSRecursiveLock *lock = OMAppKitGlobalLock();
    [lock lock];
    @try {
        return [self om_attributedStringFromMarkdown:markdown];
    } @finally {
        [lock unlock];
    }
}

- (NSAttributedString *)om_attributedStringFromMarkdown:(NSString *)markdown
{
    // No boxes from an earlier render outlive a render that ends early.
    [self setTaskItems:[NSArray array]];
    [self setSourceBlockDescriptors:nil];
    if (markdown == nil) {
        return [[[NSAttributedString alloc] initWithString:@""] autorelease];
    }

    NSString *markdownForParsing = OMMarkdownByBlankingFrontMatter(markdown);
    if (markdownForParsing == nil) {
        markdownForParsing = markdown;
    }

    BOOL perfLogging = OMPerformanceLoggingEnabled();
    NSTimeInterval totalStart = perfLogging ? OMNow() : 0.0;

    NSData *markdownData = [markdownForParsing dataUsingEncoding:NSUTF8StringEncoding];
    if (markdownData == nil) {
        return [[[NSAttributedString alloc] initWithString:@""] autorelease];
    }

    const char *bytes = (const char *)[markdownData bytes];
    size_t length = (size_t)[markdownData length];
    NSUInteger cmarkOptions = self.parsingOptions != nil ? [self.parsingOptions cmarkOptions] : (NSUInteger)CMARK_OPT_DEFAULT;
    NSArray *sourceLines = OMSourceLinesForMarkdown(markdown);
    OMBlockSignatureIndex *blockSignatures = [[[OMBlockSignatureIndex alloc] initWithSourceLines:sourceLines] autorelease];
    NSTimeInterval parseStart = perfLogging ? OMNow() : 0.0;
    cmark_node *document = OMGFMParseDocument(bytes, length, (int)cmarkOptions);
    // Before the footnotes are prepared: the sync's parse doesn't do that.
    NSMutableArray *sourceBlockDescriptors = nil;
    if (document != NULL && self.collectsSourceBlockDescriptors &&
        cmarkOptions == (NSUInteger)CMARK_OPT_DEFAULT && markdownForParsing == markdown) {
        sourceBlockDescriptors = [NSMutableArray array];
        OMCollectSourceBlockDescriptors(cmark_node_first_child(document), blockSignatures, sourceBlockDescriptors);
    }
    [self setSourceBlockDescriptors:sourceBlockDescriptors];
    if (document != NULL) {
        OMPrepareFootnotes(document);
    }
    NSTimeInterval parseMs = perfLogging ? ((OMNow() - parseStart) * 1000.0) : 0.0;
    if (document == NULL) {
        if (perfLogging) {
            NSLog(@"[Perf][Renderer] parse failed chars=%lu parse=%.1fms total=%.1fms",
                  (unsigned long)[markdown length],
                  parseMs,
                  (OMNow() - totalStart) * 1000.0);
        }
        return [[[NSAttributedString alloc] initWithString:markdown] autorelease];
    }

    NSMutableAttributedString *output = [[[NSMutableAttributedString alloc] init] autorelease];
    NSMutableDictionary *attributes = [[[self.theme baseAttributes] mutableCopy] autorelease];
    CGFloat scale = self.zoomScale > 0.01 ? self.zoomScale : 1.0;
    if (self.theme.baseFont != nil) {
        NSFont *scaledFont = OMFontAtSize(self.theme.baseFont, [self.theme.baseFont pointSize] * scale);
        if (scaledFont != nil) {
            [attributes setObject:scaledFont forKey:NSFontAttributeName];
        } else {
            [attributes setObject:self.theme.baseFont forKey:NSFontAttributeName];
        }
    }
    if ([attributes objectForKey:NSForegroundColorAttributeName] == nil && self.theme.baseTextColor != nil) {
        [attributes setObject:self.theme.baseTextColor forKey:NSForegroundColorAttributeName];
    }

    NSMutableArray *listStack = [NSMutableArray array];
    NSMutableArray *codeRanges = [NSMutableArray array];
    NSMutableArray *blockquoteRanges = [NSMutableArray array];
    NSMutableArray *blockAnchors = [NSMutableArray array];
    NSMutableArray *diagramBlocks = [NSMutableArray array];
    NSMutableArray *consumedDisplayMathLineRanges = [NSMutableArray array];
    OMMathPerfStats stats = {0};
    OMRenderContext renderContext;
    renderContext.parsingOptions = self.parsingOptions;
    renderContext.sourceLines = sourceLines;
    renderContext.blockSignatures = blockSignatures;
    renderContext.blockAnchors = blockAnchors;
    renderContext.diagramBlocks = diagramBlocks;
    renderContext.listStack = listStack;
    renderContext.quoteKinds = [NSMutableArray array];
    NSMutableArray *headings = [NSMutableArray array];
    renderContext.headings = headings;
    renderContext.headingSlugCounts = [NSMutableDictionary dictionary];
    NSMutableArray *taskItems = [NSMutableArray array];
    renderContext.sourceMarkdown = markdown;
    renderContext.sourceLineStarts = [NSMutableData data];
    renderContext.taskItems = taskItems;
    renderContext.interactiveTaskItems = self.interactiveTaskItems;
    renderContext.consumedDisplayMathLineRanges = consumedDisplayMathLineRanges;
    renderContext.rawMathSources = [NSMutableDictionary dictionary];
    renderContext.mathPerfStats = &stats;
    renderContext.layoutWidth = self.layoutWidth;
    renderContext.allowTableHorizontalOverflow = self.allowTableHorizontalOverflow;
    renderContext.asynchronousMathGenerationEnabled = self.asynchronousMathGenerationEnabled;
    renderContext.marksMarkdownStructure = self.marksMarkdownStructure;
    renderContext.structureContainers = self.marksMarkdownStructure ? [NSMutableDictionary dictionary] : nil;
    NSTimeInterval renderStart = perfLogging ? OMNow() : 0.0;
    OMRenderBlocks(document,
                   self.theme,
                   output,
                   attributes,
                   codeRanges,
                   blockquoteRanges,
                   listStack,
                   0,
                   scale,
                   self.layoutWidth,
                   &renderContext);
    NSTimeInterval renderMs = perfLogging ? ((OMNow() - renderStart) * 1000.0) : 0.0;
    [self setBlockAnchors:blockAnchors];
    [self setDiagramBlocks:diagramBlocks];
    [self setHeadings:headings];
    [self setTaskItems:taskItems];
    OMTrimTrailingNewlines(output);
    [self setCodeBlockRanges:OMRangesClampedToLength(codeRanges, [output length])];
    [self setBlockquoteRanges:OMRangesClampedToLength(blockquoteRanges, [output length])];
    OMApplyEmojiFont(output, codeRanges);
    OMSizeBlockGaps(output,
                    codeRanges,
                    (self.theme.baseFont != nil ? [self.theme.baseFont pointSize] : 14.0) * scale,
                    scale);
    OMRemoveAttributeWhereSet(output, OMHardLineBreakAttributeName);
    OMRemoveAttributeWhereSet(output, OMHTMLStyleStackAttributeName);
    OMResolvePendingRenderedObjects(output, blockAnchors, markdown);
    if (self.marksMarkdownStructure) {
        OMStructureMarkRemainingAsDecoration(output);
    }
    cmark_node_free(document);
    if (perfLogging) {
        NSLog(@"[Perf][Renderer] total=%.1fms parse=%.1fms render=%.1fms charsIn=%lu charsOut=%lu zoom=%.2f width=%.1f math(req=%lu hit=%lu miss=%lu assetHit=%lu assetMiss=%lu ok=%lu fail=%lu total=%.1fms latex=%lums/%lu dvisvgm=%lums/%lu decode=%.1fms)",
              (OMNow() - totalStart) * 1000.0,
              parseMs,
              renderMs,
              (unsigned long)[markdown length],
              (unsigned long)[output length],
              self.zoomScale,
              self.layoutWidth,
              (unsigned long)stats.mathRequests,
              (unsigned long)stats.mathCacheHits,
              (unsigned long)stats.mathCacheMisses,
              (unsigned long)stats.mathAssetCacheHits,
              (unsigned long)stats.mathAssetCacheMisses,
              (unsigned long)stats.mathRendered,
              (unsigned long)stats.mathFailures,
              stats.mathTotalSeconds * 1000.0,
              (unsigned long)(stats.latexSeconds * 1000.0 + 0.5),
              (unsigned long)stats.latexRuns,
              (unsigned long)(stats.dvisvgmSeconds * 1000.0 + 0.5),
              (unsigned long)stats.dvisvgmRuns,
              stats.svgDecodeSeconds * 1000.0);
    }
    return output;
}

- (NSColor *)backgroundColor
{
    return self.theme.baseBackgroundColor;
}


static void OMRenderParagraph(cmark_node *node,
                              OMTheme *theme,
                              NSMutableAttributedString *output,
                              NSMutableDictionary *attributes,
                              NSMutableArray *listStack,
                              NSUInteger quoteLevel,
                              CGFloat scale,
                              const OMRenderContext *renderContext)
{
    NSMutableDictionary *paraAttrs = [attributes mutableCopy];
    CGFloat indent = (CGFloat)(quoteLevel * 20.0 * scale) + OMListContentIndent(renderContext, scale);
    NSFont *font = [attributes objectForKey:NSFontAttributeName];
    CGFloat fontSize = font != nil ? [font pointSize] : (theme.baseFont != nil ? [theme.baseFont pointSize] * scale : 16.0 * scale);
    NSParagraphStyle *style = OMParagraphStyleWithIndent(indent, indent, 12.0 * scale, 0.0, 1.5, fontSize);
    [paraAttrs setObject:style forKey:NSParagraphStyleAttributeName];
    BOOL inAlert = (renderContext != NULL && [[renderContext->quoteKinds lastObject] boolValue]);
    if (quoteLevel > 0 && !inAlert && theme.blockquoteTextColor != nil) {
        [paraAttrs setObject:theme.blockquoteTextColor forKey:NSForegroundColorAttributeName];
    }

    NSUInteger paragraphStart = [output length];
    OMPrepareRawMathSources(node, renderContext);
    OMRenderInlines(node, theme, output, paraAttrs, scale, renderContext);
    [paraAttrs release];
    OMTightenHardLineBreaks(output, NSMakeRange(paragraphStart, [output length] - paragraphStart));

    if (OMIsTightList(listStack)) {
        OMAppendString(output, @"\n", attributes);
    } else {
        OMAppendString(output, @"\n\n", attributes);
    }
}

static NSString *OMHeadingAnchorSlug(NSString *title)
{
    NSString *lower = [(title != nil ? title : @"") lowercaseString];
    NSMutableCharacterSet *kept = [[[NSCharacterSet alphanumericCharacterSet] mutableCopy] autorelease];
    [kept addCharactersInString:@"_- "];
    NSMutableString *slug = [NSMutableString stringWithCapacity:[lower length]];
    NSUInteger index = 0;
    for (; index < [lower length]; index++) {
        unichar ch = [lower characterAtIndex:index];
        if (ch == ' ') {
            [slug appendString:@"-"];
        } else if ([kept characterIsMember:ch]) {
            [slug appendFormat:@"%C", ch];
        }
    }
    return slug;
}

// GitHub's de-duplication (github-slugger): a repeat of "x" becomes "x-1",
// then "x-2", skipping any slug already taken.
static NSString *OMUniqueHeadingSlug(NSString *title, NSMutableDictionary *counts)
{
    NSString *original = OMHeadingAnchorSlug(title);
    if (counts == nil) {
        return original;
    }
    NSString *slug = original;
    while ([counts objectForKey:slug] != nil) {
        NSUInteger next = [[counts objectForKey:original] unsignedIntegerValue] + 1;
        [counts setObject:[NSNumber numberWithUnsignedInteger:next] forKey:original];
        slug = [NSString stringWithFormat:@"%@-%lu", original, (unsigned long)next];
    }
    [counts setObject:[NSNumber numberWithUnsignedInteger:0] forKey:slug];
    return slug;
}

static void OMRenderHeading(cmark_node *node,
                            OMTheme *theme,
                            NSMutableAttributedString *output,
                            NSMutableDictionary *attributes,
                            NSUInteger quoteLevel,
                            CGFloat scale,
                            CGFloat layoutWidth,
                            const OMRenderContext *renderContext)
{
    int level = cmark_node_get_heading_level(node);
    NSMutableDictionary *headingAttrs = [attributes mutableCopy];
    NSDictionary *headingStyle = OMHeadingAttributes(theme, (NSUInteger)level, scale);
    [headingAttrs addEntriesFromDictionary:headingStyle];

    CGFloat indent = (CGFloat)(quoteLevel * 20.0 * scale) + OMListContentIndent(renderContext, scale);
    NSFont *font = [headingAttrs objectForKey:NSFontAttributeName];
    CGFloat fontSize = font != nil ? [font pointSize] : (theme.baseFont != nil ? [theme.baseFont pointSize] * scale : 16.0 * scale);
    // GitHub: 24px above a heading, 16px below; H1 and H2 are underlined.
    BOOL underlined = (level <= 2);
    NSMutableParagraphStyle *style = OMParagraphStyleWithIndent(indent, indent,
                                                                (underlined ? 6.0 : 12.0) * scale,
                                                                0.0, 1.25, fontSize);
    [style setParagraphSpacingBefore:8.0 * scale];
    [headingAttrs setObject:style forKey:NSParagraphStyleAttributeName];

    OMPrepareRawMathSources(node, renderContext);
    NSUInteger headingStart = [output length];
    OMRenderInlines(node, theme, output, headingAttrs, scale, renderContext);
    [headingAttrs release];
    NSRange headingRange = NSMakeRange(headingStart, [output length] - headingStart);
    if (renderContext != NULL && renderContext->headings != nil) {
        NSString *title = OMInlinePlainText(node);
        NSString *anchor = OMUniqueHeadingSlug(title, renderContext->headingSlugCounts);
        if (headingRange.length > 0) {
            [output addAttribute:OMMarkdownRendererHeadingAnchorAttributeName value:anchor range:headingRange];
        }
        [renderContext->headings addObject:[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithInt:level], OMMarkdownRendererHeadingLevelKey,
            (title != nil ? title : @""), OMMarkdownRendererHeadingTitleKey,
            anchor, OMMarkdownRendererHeadingAnchorKey,
            [NSValue valueWithRange:headingRange], OMMarkdownRendererHeadingRangeKey,
            [NSNumber numberWithInt:cmark_node_get_start_line(node)], OMMarkdownRendererHeadingSourceLineKey,
            nil]];
    }
    OMAppendString(output, @"\n", attributes);

    if (underlined && theme.hrColor != nil) {
        CGFloat availableWidth = layoutWidth > 0.0 ? (layoutWidth - indent) : 0.0;
        OMAppendRule(output, attributes, theme.hrColor, availableWidth, MAX(1.0, floor(scale + 0.5)), indent, 12.0 * scale);
    }
    OMAppendString(output, @"\n", attributes);
}


static void OMRenderCodeBlock(cmark_node *node,
                              OMTheme *theme,
                              NSMutableAttributedString *output,
                              NSMutableDictionary *attributes,
                              NSUInteger quoteLevel,
                              CGFloat scale,
                              NSMutableArray *codeRanges,
                              const OMRenderContext *renderContext)
{
    const char *literal = cmark_node_get_literal(node);
    NSString *code = literal != NULL ? [NSString stringWithUTF8String:literal] : @"";
    NSString *mermaidDiagnostic = nil;
    if (OMTryRenderMermaidDiagram(node,
                                  code,
                                  theme,
                                  output,
                                  attributes,
                                  quoteLevel,
                                  scale,
                                  renderContext,
                                  &mermaidDiagnostic)) {
        return;
    }

    NSFont *font = [attributes objectForKey:NSFontAttributeName];
    CGFloat size = font != nil ? [font pointSize] : (theme.baseFont != nil ? [theme.baseFont pointSize] * scale : 14.0 * scale);
    CGFloat blockCodeFontSize = size * 0.92;
    if (blockCodeFontSize < 11.0 * scale) {
        blockCodeFontSize = 11.0 * scale;
    }
    NSDictionary *codeAttrs = [theme codeAttributesForSize:blockCodeFontSize];

    NSMutableDictionary *blockAttrs = [attributes mutableCopy];
    [blockAttrs addEntriesFromDictionary:codeAttrs];
    NSColor *codeBackgroundColor = [blockAttrs objectForKey:NSBackgroundColorAttributeName];
    if (codeBackgroundColor != nil) {
        // Block code container background is drawn by OMDTextView; keep inline code background separate.
        [blockAttrs removeObjectForKey:NSBackgroundColorAttributeName];
    }

    CGFloat indent = (CGFloat)(quoteLevel * 20.0 * scale) + OMListContentIndent(renderContext, scale);
    CGFloat padding = 20.0 * scale;
    NSMutableParagraphStyle *style = OMParagraphStyleWithIndent(indent + padding,
                                                                indent + padding,
                                                                14.0 * scale,
                                                                0.0,
                                                                1.45,
                                                                blockCodeFontSize);
    [style setParagraphSpacingBefore:10.0 * scale];
    [style setTailIndent:-padding];
    [blockAttrs setObject:style forKey:NSParagraphStyleAttributeName];

    NSUInteger startLocation = [output length];
    NSMutableAttributedString *codeSegment = [[[NSMutableAttributedString alloc] initWithString:code
                                                                                      attributes:blockAttrs] autorelease];
    OMApplyCodeSyntaxHighlighting(node, codeSegment, codeBackgroundColor, renderContext);
    OMAppendAttributedSegment(output, codeSegment);
    if ([code length] > 0) {
        [codeRanges addObject:[NSValue valueWithRange:NSMakeRange(startLocation, [code length])]];
    }
    if (![code hasSuffix:@"\n"]) {
        OMAppendString(output, @"\n", blockAttrs);
    }
    // A diagnostic is a caption under the code box, after a blank line the
    // block gap pass sizes to clear the box's padding.
    if ([mermaidDiagnostic length] > 0) {
        OMAppendString(output, @"\n", attributes);
    }
    OMAppendMermaidDiagnostic(mermaidDiagnostic,
                              theme,
                              output,
                              blockAttrs,
                              indent + padding,
                              blockCodeFontSize,
                              scale);
    OMAppendString(output, @"\n", attributes);
    [blockAttrs release];
}

static void OMRenderThematicBreak(OMTheme *theme,
                                  NSMutableAttributedString *output,
                                  NSMutableDictionary *attributes,
                                  CGFloat layoutWidth)
{
    // GitHub draws <hr> as a bar a quarter of the text size tall.
    NSFont *font = [attributes objectForKey:NSFontAttributeName];
    CGFloat size = font != nil ? [font pointSize] : 14.0;
    NSColor *color = theme.hrColor != nil ? theme.hrColor : [NSColor lightGrayColor];
    OMAppendRule(output, attributes, color, layoutWidth, MAX(2.0, floor(size * 0.25 + 0.5)), 0.0, 12.0);
    OMAppendString(output, @"\n", attributes);
}

// For HTML's <hr> (OMMarkdownRendererHTML.m).
void OMRenderHTMLThematicBreak(OMTheme *theme,
                               NSMutableAttributedString *output,
                               NSMutableDictionary *attributes,
                               CGFloat layoutWidth)
{
    OMRenderThematicBreak(theme, output, attributes, layoutWidth);
}

static void OMRenderList(cmark_node *node,
                         OMTheme *theme,
                         NSMutableAttributedString *output,
                         NSMutableDictionary *attributes,
                         NSMutableArray *codeRanges,
                         NSMutableArray *blockquoteRanges,
                         NSMutableArray *listStack,
                         NSUInteger quoteLevel,
                         CGFloat scale,
                         CGFloat layoutWidth,
                         const OMRenderContext *renderContext)
{
    cmark_list_type type = cmark_node_get_list_type(node);
    int start = cmark_node_get_list_start(node);
    BOOL tight = cmark_node_get_list_tight(node) ? YES : NO;

    NSMutableDictionary *listInfo = [NSMutableDictionary dictionary];
    [listInfo setObject:[NSNumber numberWithInt:type] forKey:@"type"];
    [listInfo setObject:[NSNumber numberWithInt:start > 0 ? start : 1] forKey:@"index"];
    [listInfo setObject:[NSNumber numberWithBool:tight] forKey:@"tight"];
    [listStack addObject:listInfo];

    cmark_node *child = cmark_node_first_child(node);
    while (child != NULL) {
        OMRenderBlocks(child,
                       theme,
                       output,
                       attributes,
                       codeRanges,
                       blockquoteRanges,
                       listStack,
                       quoteLevel,
                       scale,
                       layoutWidth,
                       renderContext);
        child = cmark_node_next(child);
    }

    [listStack removeLastObject];
    BOOL nested = [listStack count] > 0;
    BOOL parentIsItem = NO;
    cmark_node *parent = cmark_node_parent(node);
    if (parent != NULL && cmark_node_get_type(parent) == CMARK_NODE_ITEM) {
        parentIsItem = YES;
    }
    if (parentIsItem) {
        return;
    }
    if (nested || tight) {
        OMAppendString(output, @"\n", attributes);
    } else {
        // Loose items already end in a blank line; top it up to one.
        NSString *text = [output string];
        NSUInteger trailing = 0;
        while (trailing < 2 && trailing < [text length] &&
               [text characterAtIndex:([text length] - 1 - trailing)] == '\n') {
            trailing += 1;
        }
        for (; trailing < 2; trailing++) {
            OMAppendString(output, @"\n", attributes);
        }
    }
}

// The UTF-16 index in the source where a 1-based line starts, counting lines
// as cmark does ("\n", "\r\n" and a lone "\r" each end one); NSNotFound past
// the end. The starts are found once per render, when first needed.
static NSUInteger OMSourceLineStart(const OMRenderContext *renderContext, NSUInteger line)
{
    NSString *markdown = renderContext != NULL ? renderContext->sourceMarkdown : nil;
    NSMutableData *starts = renderContext != NULL ? renderContext->sourceLineStarts : nil;
    if (markdown == nil || starts == nil || line == 0) {
        return NSNotFound;
    }
    if ([starts length] == 0) {
        NSUInteger length = [markdown length];
        NSUInteger start = 0;
        NSUInteger index = 0;
        [starts appendBytes:&start length:sizeof(start)];
        while (index < length) {
            unichar character = [markdown characterAtIndex:index];
            if (character == '\r' && index + 1 < length && [markdown characterAtIndex:index + 1] == '\n') {
                index += 1;
            }
            index += 1;
            if (character == '\n' || character == '\r') {
                start = index;
                [starts appendBytes:&start length:sizeof(start)];
            }
        }
    }
    if (line > [starts length] / sizeof(NSUInteger)) {
        return NSNotFound;
    }
    return ((const NSUInteger *)[starts bytes])[line - 1];
}

// The UTF-16 index of a 1-based byte column (cmark's columns count UTF-8
// bytes) on the line starting at lineStart; NSNotFound if the line is
// shorter or the column falls inside a character.
static NSUInteger OMSourceIndexForByteColumn(NSString *markdown, NSUInteger lineStart, NSUInteger column)
{
    NSUInteger length = [markdown length];
    NSUInteger target = column - 1;
    NSUInteger bytes = 0;
    NSUInteger index = lineStart;
    while (bytes < target && index < length) {
        unichar character = [markdown characterAtIndex:index];
        if (character == '\n' || character == '\r') {
            return NSNotFound;
        }
        if (character < 0x80) {
            bytes += 1;
        } else if (character < 0x800) {
            bytes += 2;
        } else if (character >= 0xD800 && character <= 0xDBFF && index + 1 < length) {
            bytes += 4;
            index += 1;
        } else {
            bytes += 3;
        }
        index += 1;
    }
    return bytes == target ? index : NSNotFound;
}

// Where a task item's state is in the source: the index of the character
// between its brackets. cmark starts an item at its list marker; after the
// marker and its spaces come "[ ]", "[x]" or "[X]", which must agree with
// the parsed state. NSNotFound if anything differs, so a box is only ever
// tied to its own brackets (not to a "[ ]" further on, in code or text).
static NSUInteger OMTaskItemSourceLocation(cmark_node *item, BOOL checked, const OMRenderContext *renderContext)
{
    int line = cmark_node_get_start_line(item);
    int column = cmark_node_get_start_column(item);
    NSString *markdown = renderContext != NULL ? renderContext->sourceMarkdown : nil;
    if (markdown == nil || line < 1 || column < 1) {
        return NSNotFound;
    }
    NSUInteger lineStart = OMSourceLineStart(renderContext, (NSUInteger)line);
    if (lineStart == NSNotFound) {
        return NSNotFound;
    }
    NSUInteger index = OMSourceIndexForByteColumn(markdown, lineStart, (NSUInteger)column);
    NSUInteger length = [markdown length];
    if (index == NSNotFound || index >= length) {
        return NSNotFound;
    }

    unichar character = [markdown characterAtIndex:index];
    if (character == '-' || character == '+' || character == '*') {
        index += 1;
    } else {
        NSUInteger digits = 0;
        while (index < length && digits <= 9) {
            character = [markdown characterAtIndex:index];
            if (character < '0' || character > '9') {
                break;
            }
            digits += 1;
            index += 1;
        }
        if (digits == 0 || digits > 9 || index >= length) {
            return NSNotFound;
        }
        character = [markdown characterAtIndex:index];
        if (character != '.' && character != ')') {
            return NSNotFound;
        }
        index += 1;
    }

    NSUInteger spaces = 0;
    while (index < length) {
        character = [markdown characterAtIndex:index];
        if (character != ' ' && character != '\t') {
            break;
        }
        spaces += 1;
        index += 1;
    }
    if (spaces == 0 || index + 2 >= length) {
        return NSNotFound;
    }
    if ([markdown characterAtIndex:index] != '[' || [markdown characterAtIndex:index + 2] != ']') {
        return NSNotFound;
    }
    unichar state = [markdown characterAtIndex:index + 1];
    BOOL sourceChecked = (state == 'x' || state == 'X');
    if ((state != ' ' && !sourceChecked) || sourceChecked != checked) {
        return NSNotFound;
    }
    return index + 1;
}

static void OMRenderListItem(cmark_node *node,
                             OMTheme *theme,
                             NSMutableAttributedString *output,
                             NSMutableDictionary *attributes,
                             NSMutableArray *codeRanges,
                             NSMutableArray *blockquoteRanges,
                             NSMutableArray *listStack,
                             NSUInteger quoteLevel,
                             CGFloat scale,
                             CGFloat layoutWidth,
                             const OMRenderContext *renderContext)
{
    NSUInteger startLocation = [output length];
    NSString *prefix = OMListPrefix(listStack);
    NSUInteger taskLocation = NSNotFound;
    BOOL taskChecked = NO;
    if (OMGFMNodeIsTaskItem(node)) {
        taskChecked = cmark_gfm_extensions_get_tasklist_item_checked(node) ? YES : NO;
        NSString *box = taskChecked ? @"\u2611 " : @"\u2610 ";
        BOOL bullet = ((cmark_list_type)[[OMListContext(listStack) objectForKey:@"type"] intValue] == CMARK_BULLET_LIST);
        prefix = bullet ? box : [prefix stringByAppendingString:box];
        taskLocation = OMTaskItemSourceLocation(node, taskChecked, renderContext);
    }
    OMAppendListMarker(output, prefix, attributes);
    // Match wrapped lines to the text after the marker, whose width depends
    // on the marker character and its fallback font (#381).
    CGFloat prefixWidth = [[output attributedSubstringFromRange:NSMakeRange(startLocation, [prefix length])] size].width;
    CGFloat listIndent = (CGFloat)([listStack count] * 18.0 * scale);
    CGFloat contentIndent = listIndent + prefixWidth;
    [OMListContext(listStack) setObject:[NSNumber numberWithDouble:contentIndent]
                              forKey:OMListContentIndentKey];
    if (taskLocation != NSNotFound && renderContext->taskItems != nil) {
        // The box is the prefix's next-to-last character; a space follows it.
        NSRange boxRange = NSMakeRange(startLocation + [prefix length] - 2, 1);
        [output addAttribute:OMMarkdownRendererTaskItemAttributeName
                       value:[NSNumber numberWithBool:YES]
                       range:boxRange];
        if (renderContext->interactiveTaskItems) {
            [output addAttribute:NSCursorAttributeName value:[NSCursor pointingHandCursor] range:boxRange];
        }
        [renderContext->taskItems addObject:[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithBool:taskChecked], OMMarkdownRendererTaskItemCheckedKey,
            [NSNumber numberWithInt:cmark_node_get_start_line(node)], OMMarkdownRendererTaskItemSourceLineKey,
            [NSNumber numberWithUnsignedInteger:taskLocation], OMMarkdownRendererTaskItemSourceLocationKey,
            nil]];
    }

    cmark_node *child = cmark_node_first_child(node);
    while (child != NULL) {
        OMRenderBlocks(child,
                       theme,
                       output,
                       attributes,
                       codeRanges,
                       blockquoteRanges,
                       listStack,
                       quoteLevel,
                       scale,
                       layoutWidth,
                       renderContext);
        child = cmark_node_next(child);
    }

    NSUInteger endLocation = [output length];
    CGFloat baseIndent = (CGFloat)(quoteLevel * 20.0 * scale);
    NSFont *font = [attributes objectForKey:NSFontAttributeName];
    CGFloat fontSize = font != nil ? [font pointSize] : (theme.baseFont != nil ? [theme.baseFont pointSize] * scale : 16.0 * scale);
    BOOL hasNestedList = NO;
    cmark_node *scan = cmark_node_first_child(node);
    while (scan != NULL) {
        if (cmark_node_get_type(scan) == CMARK_NODE_LIST) {
            hasNestedList = YES;
            break;
        }
        scan = cmark_node_next(scan);
    }
    CGFloat spacingAfter = [listStack count] > 1 ? 2.0 * scale : 8.0 * scale;
    if (hasNestedList) {
        spacingAfter = 2.0 * scale;
    }
    NSParagraphStyle *style = OMParagraphStyleWithIndent(baseIndent + listIndent,
                                                        baseIndent + contentIndent,
                                                        spacingAfter,
                                                        0.0,
                                                        1.5,
                                                        fontSize);
    if (endLocation > startLocation) {
        NSString *text = [output string];
        NSRange searchRange = NSMakeRange(startLocation, endLocation - startLocation);
        NSRange newlineRange = [text rangeOfString:@"\n" options:0 range:searchRange];
        NSUInteger lineEnd = newlineRange.location != NSNotFound ? newlineRange.location : endLocation;
        if (lineEnd > startLocation) {
            [output addAttribute:NSParagraphStyleAttributeName
                           value:style
                           range:NSMakeRange(startLocation, lineEnd - startLocation)];
        }
    }
    OMIncrementListIndex(listStack);
}

// GitHub alerts: a block quote whose first line is exactly "[!NOTE]",
// "[!TIP]", "[!IMPORTANT]", "[!WARNING]" or "[!CAUTION]".
static NSString *OMAlertKindForBlockquote(cmark_node *node, const OMRenderContext *renderContext)
{
    NSArray *sourceLines = renderContext != NULL ? renderContext->sourceLines : nil;
    int line = cmark_node_get_start_line(node);
    if (sourceLines == nil || line < 1 || (NSUInteger)line > [sourceLines count]) {
        return nil;
    }
    // The marker line carries one ">" per enclosing quote.
    NSUInteger depth = 0;
    cmark_node *ancestor = node;
    for (; ancestor != NULL; ancestor = cmark_node_parent(ancestor)) {
        if (cmark_node_get_type(ancestor) == CMARK_NODE_BLOCK_QUOTE) {
            depth += 1;
        }
    }
    NSString *text = [sourceLines objectAtIndex:(NSUInteger)line - 1];
    NSCharacterSet *spaces = [NSCharacterSet whitespaceCharacterSet];
    NSUInteger index = 0;
    NSUInteger markers = 0;
    while (index < [text length]) {
        unichar ch = [text characterAtIndex:index];
        if (ch == '>') {
            markers += 1;
        } else if (![spaces characterIsMember:ch]) {
            break;
        }
        index += 1;
    }
    if (markers != depth) {
        return nil;
    }
    NSString *rest = [[[text substringFromIndex:index] stringByTrimmingCharactersInSet:spaces] uppercaseString];
    NSArray *kinds = [NSArray arrayWithObjects:@"NOTE", @"TIP", @"IMPORTANT", @"WARNING", @"CAUTION", nil];
    for (NSString *kind in kinds) {
        if ([rest isEqualToString:[NSString stringWithFormat:@"[!%@]", kind]]) {
            return kind;
        }
    }
    return nil;
}

// Drops the marker line from the quote's first paragraph (the paragraph
// itself when the marker was all it held).
static void OMStripAlertMarker(cmark_node *quote)
{
    cmark_node *paragraph = cmark_node_first_child(quote);
    if (paragraph == NULL || cmark_node_get_type(paragraph) != CMARK_NODE_PARAGRAPH) {
        return;
    }
    cmark_node *child = cmark_node_first_child(paragraph);
    while (child != NULL) {
        cmark_node *next = cmark_node_next(child);
        cmark_node_type type = cmark_node_get_type(child);
        cmark_node_free(child);
        child = next;
        if (type == CMARK_NODE_SOFTBREAK || type == CMARK_NODE_LINEBREAK) {
            break;
        }
    }
    if (cmark_node_first_child(paragraph) == NULL) {
        cmark_node_free(paragraph);
    }
}

// GitHub's alert colours (light and dark palettes) and titles.
static NSColor *OMAlertColor(NSString *kind, OMTheme *theme)
{
    BOOL dark = [theme isDark];
    NSDictionary *light = [NSDictionary dictionaryWithObjectsAndKeys:
                           @"#0969da", @"NOTE", @"#1a7f37", @"TIP", @"#8250df", @"IMPORTANT",
                           @"#9a6700", @"WARNING", @"#d1242f", @"CAUTION", nil];
    NSDictionary *darkColors = [NSDictionary dictionaryWithObjectsAndKeys:
                                @"#4493f8", @"NOTE", @"#3fb950", @"TIP", @"#ab7df8", @"IMPORTANT",
                                @"#d29922", @"WARNING", @"#f85149", @"CAUTION", nil];
    NSString *hex = [(dark ? darkColors : light) objectForKey:kind];
    unsigned int value = 0;
    if (hex == nil || ![[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&value]) {
        return theme.linkColor;
    }
    return [NSColor colorWithCalibratedRed:((value >> 16) & 0xff) / 255.0
                                     green:((value >> 8) & 0xff) / 255.0
                                      blue:(value & 0xff) / 255.0
                                     alpha:1.0];
}

static void OMAppendAlertTitle(NSString *kind,
                               NSColor *color,
                               OMTheme *theme,
                               NSMutableAttributedString *output,
                               NSMutableDictionary *attributes,
                               NSUInteger quoteLevel,
                               CGFloat scale,
                               const OMRenderContext *renderContext)
{
    NSString *title = [[kind substringToIndex:1] stringByAppendingString:[[kind substringFromIndex:1] lowercaseString]];
    NSMutableDictionary *titleAttrs = [attributes mutableCopy];
    NSFont *font = [attributes objectForKey:NSFontAttributeName];
    CGFloat fontSize = font != nil ? [font pointSize] : 14.0 * scale;
    NSFont *bold = font != nil ? OMFontWithTraits(font, NSBoldFontMask) : [NSFont boldSystemFontOfSize:fontSize];
    if (bold != nil) {
        [titleAttrs setObject:bold forKey:NSFontAttributeName];
    }
    if (color != nil) {
        [titleAttrs setObject:color forKey:NSForegroundColorAttributeName];
    }
    CGFloat indent = (CGFloat)(quoteLevel * 20.0 * scale) + OMListContentIndent(renderContext, scale);
    [titleAttrs setObject:OMParagraphStyleWithIndent(indent, indent, 4.0 * scale, 0.0, 1.5, fontSize)
                   forKey:NSParagraphStyleAttributeName];
    OMAppendString(output, title, titleAttrs);
    OMAppendString(output, @"\n", titleAttrs);
    [titleAttrs release];
}

// A footnote's label ("note" for "[^note]"), from its definition.
static NSString *OMFootnoteLabel(cmark_node *definition)
{
    const char *label = definition != NULL ? cmark_node_get_literal(definition) : NULL;
    return label != NULL ? [NSString stringWithUTF8String:label] : nil;
}

// Numbers each footnote reference among the references to the same note
// (in its user data: 1, 2 ... for "fnref-label", "fnref-label-2" ..., as
// cmark-gfm's HTML has it), and ends each note with a link back to each of
// its references, in its last paragraph or else a paragraph of their own.
static void OMPrepareFootnotes(cmark_node *document)
{
    BOOL hasReferences = NO;
    cmark_iter *iter = cmark_iter_new(document);
    cmark_event_type event;
    while ((event = cmark_iter_next(iter)) != CMARK_EVENT_DONE) {
        cmark_node *node = cmark_iter_get_node(iter);
        if (event != CMARK_EVENT_ENTER || cmark_node_get_type(node) != CMARK_NODE_FOOTNOTE_REFERENCE) {
            continue;
        }
        cmark_node *definition = cmark_node_parent_footnote_def(node);
        if (definition == NULL) {
            continue;
        }
        intptr_t index = (intptr_t)cmark_node_get_user_data(definition) + 1;
        cmark_node_set_user_data(definition, (void *)index);
        cmark_node_set_user_data(node, (void *)index);
        hasReferences = YES;
    }
    cmark_iter_free(iter);
    if (!hasReferences) {
        return;
    }

    cmark_node *definition = cmark_node_first_child(document);
    for (; definition != NULL; definition = cmark_node_next(definition)) {
        if (cmark_node_get_type(definition) != CMARK_NODE_FOOTNOTE_DEFINITION) {
            continue;
        }
        intptr_t count = (intptr_t)cmark_node_get_user_data(definition);
        NSString *label = OMFootnoteLabel(definition);
        if (count <= 0 || [label length] == 0) {
            continue;
        }
        cmark_node *paragraph = cmark_node_last_child(definition);
        if (paragraph == NULL || cmark_node_get_type(paragraph) != CMARK_NODE_PARAGRAPH) {
            paragraph = cmark_node_new(CMARK_NODE_PARAGRAPH);
            cmark_node_append_child(definition, paragraph);
        }
        intptr_t index = 1;
        for (; index <= count; index++) {
            if (cmark_node_first_child(paragraph) != NULL) {
                cmark_node *space = cmark_node_new(CMARK_NODE_TEXT);
                cmark_node_set_literal(space, " ");
                cmark_node_append_child(paragraph, space);
            }
            NSString *target = (index == 1
                                ? [NSString stringWithFormat:@"#fnref-%@", label]
                                : [NSString stringWithFormat:@"#fnref-%@-%ld", label, (long)index]);
            NSString *title = (index == 1
                               ? @"Back to reference"
                               : [NSString stringWithFormat:@"Back to reference %ld", (long)index]);
            // U+21A9 LEFTWARDS ARROW WITH HOOK, then the reference's number
            // after the first, as GitHub shows them.
            NSString *text = (index == 1
                              ? @"\u21A9"
                              : [NSString stringWithFormat:@"\u21A9%ld", (long)index]);
            cmark_node *link = cmark_node_new(CMARK_NODE_LINK);
            cmark_node_set_user_data(link, (void *)&OMFootnoteBackLinkMarker);
            cmark_node_set_url(link, [target UTF8String]);
            cmark_node_set_title(link, [title UTF8String]);
            cmark_node *linkText = cmark_node_new(CMARK_NODE_TEXT);
            cmark_node_set_literal(linkText, [text UTF8String]);
            cmark_node_append_child(link, linkText);
            cmark_node_append_child(paragraph, link);
        }
    }
}

// Footnotes come last in the document (cmark-gfm moves them there, in order
// of first reference): a rule, then each note as a numbered item.
static void OMRenderFootnoteDefinition(cmark_node *node,
                                       OMTheme *theme,
                                       NSMutableAttributedString *output,
                                       NSMutableDictionary *attributes,
                                       NSMutableArray *codeRanges,
                                       NSMutableArray *blockquoteRanges,
                                       NSMutableArray *listStack,
                                       NSUInteger quoteLevel,
                                       CGFloat scale,
                                       CGFloat layoutWidth,
                                       const OMRenderContext *renderContext)
{
    NSUInteger number = 1;
    cmark_node *previous = cmark_node_previous(node);
    for (; previous != NULL; previous = cmark_node_previous(previous)) {
        if (cmark_node_get_type(previous) == CMARK_NODE_FOOTNOTE_DEFINITION) {
            number += 1;
        }
    }
    if (number == 1) {
        OMRenderThematicBreak(theme, output, attributes, layoutWidth);
    }
    NSMutableDictionary *listInfo = [NSMutableDictionary dictionary];
    [listInfo setObject:[NSNumber numberWithInt:CMARK_ORDERED_LIST] forKey:@"type"];
    [listInfo setObject:[NSNumber numberWithUnsignedInteger:number] forKey:@"index"];
    [listInfo setObject:[NSNumber numberWithBool:YES] forKey:@"tight"];
    [listStack addObject:listInfo];
    NSUInteger noteStart = [output length];
    OMRenderListItem(node, theme, output, attributes, codeRanges, blockquoteRanges, listStack, quoteLevel, scale, layoutWidth, renderContext);
    [listStack removeLastObject];
    // The note's anchor goes on its first character only: references
    // inside the note keep their own.
    NSString *label = OMFootnoteLabel(node);
    if ([label length] > 0 && [output length] > noteStart) {
        [output addAttribute:OMMarkdownRendererFootnoteAnchorAttributeName
                       value:[@"fn-" stringByAppendingString:label]
                       range:NSMakeRange(noteStart, 1)];
    }
}

static void OMRenderBlocks(cmark_node *node,
                           OMTheme *theme,
                           NSMutableAttributedString *output,
                           NSMutableDictionary *attributes,
                           NSMutableArray *codeRanges,
                           NSMutableArray *blockquoteRanges,
                           NSMutableArray *listStack,
                           NSUInteger quoteLevel,
                           CGFloat scale,
                           CGFloat layoutWidth,
                           const OMRenderContext *renderContext)
{
    NSUInteger startLocation = [output length];
    cmark_node_type type = cmark_node_get_type(node);
    NSUInteger sourceStartLine = 0;
    BOOL hasSourceLineBounds = OMNodeLineBounds(node, &sourceStartLine, NULL);
    if (hasSourceLineBounds && OMDisplayMathLineAlreadyConsumed(sourceStartLine, renderContext)) {
        return;
    }
    if (OMTryRenderRawDisplayMathBlock(node,
                                       theme,
                                       output,
                                       attributes,
                                       listStack,
                                       scale,
                                       renderContext)) {
        OMMarkLeafBlock(node, OMMarkdownBlockParagraph, startLocation, output, renderContext);
        return;
    }
    if (type == CMARK_NODE_BLOCK_QUOTE) {
        NSString *alertKind = OMAlertKindForBlockquote(node, renderContext);
        NSColor *alertColor = nil;
        if (alertKind != nil && OMMarksStructure(renderContext)) {
            OMMarkdownContainer *quote = OMStructureContainerForNode(node, renderContext);
            [quote->alertKind release];
            quote->alertKind = [alertKind copy];
        }
        if (alertKind != nil) {
            OMStripAlertMarker(node);
            alertColor = OMAlertColor(alertKind, theme);
            OMAppendAlertTitle(alertKind, alertColor, theme, output, attributes, quoteLevel + 1, scale, renderContext);
        }
        if (renderContext != NULL) {
            [renderContext->quoteKinds addObject:[NSNumber numberWithBool:(alertKind != nil)]];
        }
        cmark_node *child = cmark_node_first_child(node);
        while (child != NULL) {
            OMRenderBlocks(child,
                           theme,
                           output,
                           attributes,
                           codeRanges,
                           blockquoteRanges,
                           listStack,
                           quoteLevel + 1,
                           scale,
                           layoutWidth,
                           renderContext);
            child = cmark_node_next(child);
        }
        NSUInteger endLocation = [output length];
        if (endLocation > startLocation) {
            // The bar stops at the quote's last line, not in the gap after it.
            NSUInteger barEnd = endLocation;
            NSString *text = [output string];
            while (barEnd > startLocation + 1 && [text characterAtIndex:barEnd - 1] == '\n' &&
                   [text characterAtIndex:barEnd - 2] == '\n') {
                barEnd -= 1;
            }
            [blockquoteRanges addObject:[NSValue valueWithRange:NSMakeRange(startLocation, barEnd - startLocation)]];
            if (alertColor != nil) {
                [output addAttribute:OMMarkdownRendererBlockquoteColorAttributeName
                               value:alertColor
                               range:NSMakeRange(startLocation, barEnd - startLocation)];
            }
            OMRecordBlockAnchor(node, startLocation, endLocation, renderContext);
        }
        if (renderContext != NULL) {
            [renderContext->quoteKinds removeLastObject];
        }
        return;
    }
    // Extension node types are assigned at run time, so they can't be cases.
    if (type == CMARK_NODE_TABLE) {
        OMRenderGFMTable(node, theme, output, attributes, listStack, quoteLevel, scale, layoutWidth, renderContext);
        OMMarkLeafBlock(node, OMMarkdownBlockTable, startLocation, output, renderContext);
        OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
        return;
    }
    if (type == CMARK_NODE_FOOTNOTE_DEFINITION) {
        OMRenderFootnoteDefinition(node, theme, output, attributes, codeRanges, blockquoteRanges,
                                   listStack, quoteLevel, scale, layoutWidth, renderContext);
        OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
        return;
    }
    switch (type) {
        case CMARK_NODE_DOCUMENT:
            break;
        case CMARK_NODE_PARAGRAPH:
            OMRenderParagraph(node, theme, output, attributes, listStack, quoteLevel, scale, renderContext);
            OMMarkLeafBlock(node, OMMarkdownBlockParagraph, startLocation, output, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        case CMARK_NODE_HEADING:
            OMRenderHeading(node, theme, output, attributes, quoteLevel, scale, layoutWidth, renderContext);
            OMMarkLeafBlock(node, OMMarkdownBlockHeading, startLocation, output, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        case CMARK_NODE_CODE_BLOCK:
            OMRenderCodeBlock(node, theme, output, attributes, quoteLevel, scale, codeRanges, renderContext);
            OMMarkLeafBlock(node, OMMarkdownBlockCode, startLocation, output, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        case CMARK_NODE_THEMATIC_BREAK:
            OMRenderThematicBreak(theme, output, attributes, layoutWidth);
            OMMarkLeafBlock(node, OMMarkdownBlockThematicBreak, startLocation, output, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        case CMARK_NODE_BLOCK_QUOTE:
            quoteLevel += 1;
            break;
        case CMARK_NODE_LIST:
            OMRenderList(node, theme, output, attributes, codeRanges, blockquoteRanges, listStack, quoteLevel, scale, layoutWidth, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        case CMARK_NODE_ITEM:
            OMRenderListItem(node, theme, output, attributes, codeRanges, blockquoteRanges, listStack, quoteLevel, scale, layoutWidth, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        case CMARK_NODE_HTML_BLOCK: {
            const char *literal = cmark_node_get_literal(node);
            OMAppendHTMLLiteral(literal, output, attributes, YES, theme, scale, renderContext);
            OMMarkLeafBlock(node, OMMarkdownBlockHTML, startLocation, output, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        }
        case CMARK_NODE_CUSTOM_BLOCK: {
            const char *literal = cmark_node_get_literal(node);
            OMAppendHTMLLiteral(literal, output, attributes, YES, theme, scale, renderContext);
            OMMarkLeafBlock(node, OMMarkdownBlockHTML, startLocation, output, renderContext);
            OMRecordBlockAnchor(node, startLocation, [output length], renderContext);
            return;
        }
        default:
            break;
    }

    cmark_node *child = cmark_node_first_child(node);
    while (child != NULL) {
        OMRenderBlocks(child,
                       theme,
                       output,
                       attributes,
                       codeRanges,
                       blockquoteRanges,
                       listStack,
                       quoteLevel,
                       scale,
                       layoutWidth,
                       renderContext);
        child = cmark_node_next(child);
    }
}

// An image shown as its text, written back as its Markdown.
static void OMAppendImageFallbackText(NSMutableAttributedString *output,
                                      cmark_node *image,
                                      NSDictionary *attributes,
                                      const OMRenderContext *renderContext)
{
    if (!OMMarksStructure(renderContext)) {
        OMAppendString(output, OMFallbackImageTextForNode(image), attributes);
        return;
    }
    NSMutableDictionary *marked = [[attributes mutableCopy] autorelease];
    OMStructureSetVerbatim(marked, OMImageMarkdownForNode(image), OMNextStructureParity(@"verbatims", renderContext));
    OMAppendString(output, OMFallbackImageTextForNode(image), marked);
}

void OMRenderInlines(cmark_node *node,
                     OMTheme *theme,
                     NSMutableAttributedString *output,
                     NSMutableDictionary *attributes,
                     CGFloat scale,
                     const OMRenderContext *renderContext)
{
    cmark_node *child = cmark_node_first_child(node);
    while (child != NULL) {
        cmark_node_type type = cmark_node_get_type(child);
        if (type == CMARK_NODE_STRIKETHROUGH) {
            NSMutableDictionary *struckAttrs = [attributes mutableCopy];
            [struckAttrs setObject:[NSNumber numberWithInteger:NSUnderlineStyleSingle]
                            forKey:NSStrikethroughStyleAttributeName];
            if (OMMarksStructure(renderContext)) {
                OMStructureAddInlineMarks(struckAttrs, OMMarkdownInlineStrikethrough);
            }
            OMRenderInlines(child, theme, output, struckAttrs, scale, renderContext);
            [struckAttrs release];
            child = cmark_node_next(child);
            continue;
        }
        switch (type) {
            case CMARK_NODE_TEXT: {
                BOOL renderedDisplayMath = NO;
                cmark_node *nextAfterDisplayMath = OMTryAppendMultiNodeDisplayMath(child,
                                                                                    theme,
                                                                                    output,
                                                                                    attributes,
                                                                                    scale,
                                                                                    &renderedDisplayMath,
                                                                                    renderContext);
                if (renderedDisplayMath) {
                    child = nextAfterDisplayMath;
                    continue;
                }
                const char *literal = cmark_node_get_literal(child);
                NSString *text = literal != NULL ? [NSString stringWithUTF8String:literal] : @"";
#if defined(GNUSTEP)
                NSUInteger textStart = [output length];
#endif
                if (OMTextNodeIsLinkAddress(child, text)) {
                    OMAppendString(output, text, attributes);
                } else {
                    OMAppendTextWithMathSpans(text, theme, output, attributes, scale, renderContext);
                }
#if defined(GNUSTEP)
                OMApplyTextFallbackFonts(output, textStart);
#endif
                break;
            }
            case CMARK_NODE_FOOTNOTE_REFERENCE: {
                // The literal is the footnote's number.
                const char *literal = cmark_node_get_literal(child);
                NSString *number = literal != NULL ? [NSString stringWithUTF8String:literal] : @"";
                NSMutableDictionary *refAttrs = [attributes mutableCopy];
                NSFont *font = [attributes objectForKey:NSFontAttributeName];
                CGFloat size = font != nil ? [font pointSize] : 14.0 * scale;
                NSFont *smaller = font != nil ? OMFontAtSize(font, size * 0.72) : nil;
                if (smaller != nil) {
                    [refAttrs setObject:smaller forKey:NSFontAttributeName];
                }
                // GNUstep applies NSBaselineOffsetAttributeName upside down; superscript
                // is raised correctly on both GNUstep and macOS.
                [refAttrs setObject:[NSNumber numberWithInt:1] forKey:NSSuperscriptAttributeName];
                if (theme.linkColor != nil) {
                    [refAttrs setObject:theme.linkColor forKey:NSForegroundColorAttributeName];
                }
                // A link to the note, and this reference's anchor for the
                // note's link back (see OMPrepareFootnotes).
                NSString *label = OMFootnoteLabel(cmark_node_parent_footnote_def(child));
                if ([label length] > 0) {
                    NSURL *noteURL = OMResolvedLinkURL([@"#fn-" stringByAppendingString:label], renderContext);
                    if (noteURL != nil) {
                        [refAttrs setObject:noteURL forKey:NSLinkAttributeName];
                    }
                    intptr_t index = (intptr_t)cmark_node_get_user_data(child);
                    NSString *anchor = (index > 1
                                        ? [NSString stringWithFormat:@"fnref-%@-%ld", label, (long)index]
                                        : [@"fnref-" stringByAppendingString:label]);
                    [refAttrs setObject:anchor forKey:OMMarkdownRendererFootnoteAnchorAttributeName];
                    if (OMMarksStructure(renderContext)) {
                        OMStructureSetVerbatim(refAttrs, [NSString stringWithFormat:@"[^%@]", label], OMNextStructureParity(@"verbatims", renderContext));
                    }
                }
                OMAppendString(output, number, refAttrs);
                [refAttrs release];
                break;
            }
            case CMARK_NODE_SOFTBREAK:
                // None right after a line break (an HTML <br> at a line's end).
                if ([output length] == 0 || [[output string] characterAtIndex:[output length] - 1] != '\n') {
                    OMAppendString(output, @" ", attributes);
                }
                break;
            case CMARK_NODE_LINEBREAK: {
                NSMutableDictionary *breakAttrs = [attributes mutableCopy];
                [breakAttrs setObject:[NSNumber numberWithBool:YES] forKey:OMHardLineBreakAttributeName];
                OMAppendString(output, @"\n", breakAttrs);
                [breakAttrs release];
                break;
            }
            case CMARK_NODE_CODE: {
                const char *literal = cmark_node_get_literal(child);
                NSString *text = literal != NULL ? [NSString stringWithUTF8String:literal] : @"";
                NSFont *font = [attributes objectForKey:NSFontAttributeName];
                CGFloat size = font != nil ? [font pointSize] : (theme.baseFont != nil ? [theme.baseFont pointSize] * scale : 14.0 * scale);
                NSDictionary *codeAttrs = [theme codeAttributesForSize:size];
                NSMutableDictionary *inlineAttrs = [attributes mutableCopy];
                [inlineAttrs addEntriesFromDictionary:codeAttrs];
                if (OMMarksStructure(renderContext)) {
                    OMStructureAddInlineMarks(inlineAttrs, OMMarkdownInlineCode);
                }
                OMAppendString(output, text, inlineAttrs);
                [inlineAttrs release];
                break;
            }
            case CMARK_NODE_EMPH: {
                NSMutableDictionary *emphAttrs = [attributes mutableCopy];
                NSFont *font = [emphAttrs objectForKey:NSFontAttributeName];
                NSFont *newFont = OMFontWithTraits(font, NSItalicFontMask);
                if (newFont != nil) {
                    [emphAttrs setObject:newFont forKey:NSFontAttributeName];
                }
                OMApplyItalicFallbackIfNeeded(emphAttrs, font, newFont);
                if (OMMarksStructure(renderContext)) {
                    OMStructureAddInlineMarks(emphAttrs, OMMarkdownInlineEmphasis);
                }
                OMRenderInlines(child, theme, output, emphAttrs, scale, renderContext);
                [emphAttrs release];
                break;
            }
            case CMARK_NODE_STRONG: {
                NSMutableDictionary *strongAttrs = [attributes mutableCopy];
                NSFont *font = [strongAttrs objectForKey:NSFontAttributeName];
                NSFont *newFont = OMFontWithTraits(font, NSBoldFontMask);
                if (newFont != nil) {
                    [strongAttrs setObject:newFont forKey:NSFontAttributeName];
                }
                if (OMMarksStructure(renderContext)) {
                    OMStructureAddInlineMarks(strongAttrs, OMMarkdownInlineStrong);
                }
                OMRenderInlines(child, theme, output, strongAttrs, scale, renderContext);
                [strongAttrs release];
                break;
            }
            case CMARK_NODE_LINK: {
                const char *url = cmark_node_get_url(child);
                NSString *urlString = url != NULL ? [NSString stringWithUTF8String:url] : @"";
                NSMutableDictionary *linkAttrs = [attributes mutableCopy];
                BOOL hasValidLinkURL = NO;
                if ([urlString length] > 0) {
                    NSURL *linkURL = OMResolvedLinkURL(urlString, renderContext);
                    if (linkURL != nil) {
                        [linkAttrs setObject:linkURL forKey:NSLinkAttributeName];
                        hasValidLinkURL = YES;
                    }
                }
                if (hasValidLinkURL && theme.linkColor != nil) {
                    [linkAttrs setObject:theme.linkColor forKey:NSForegroundColorAttributeName];
                }
                // The link's title, else where it goes (the viewer has no status bar).
                const char *linkTitle = cmark_node_get_title(child);
                NSString *toolTip = (linkTitle != NULL && linkTitle[0] != '\0')
                    ? [NSString stringWithUTF8String:linkTitle]
                    : urlString;
                if ([toolTip length] > 0 && hasValidLinkURL) {
                    [linkAttrs setObject:toolTip forKey:NSToolTipAttributeName];
                }
                if (OMMarksStructure(renderContext)) {
                    if (cmark_node_get_user_data(child) == (void *)&OMFootnoteBackLinkMarker) {
                        OMStructureSetDecoration(linkAttrs);
                    } else {
                        OMStructureSetLink(linkAttrs,
                                           urlString,
                                           (linkTitle != NULL ? [NSString stringWithUTF8String:linkTitle] : nil));
                    }
                }
                OMRenderInlines(child, theme, output, linkAttrs, scale, renderContext);
                [linkAttrs release];
                break;
            }
            case CMARK_NODE_IMAGE: {
                if (!OMShouldRenderImages(renderContext)) {
                    OMAppendImageFallbackText(output, child, attributes, renderContext);
                } else {
                    NSAttributedString *attachment = OMImageAttachmentAttributedString(child,
                                                                                       attributes,
                                                                                       scale,
                                                                                       renderContext);
                    if (attachment != nil) {
                        NSUInteger objectStart = [output length];
                        OMAppendAttributedSegment(output, attachment);
                        const char *imageTitle = cmark_node_get_title(child);
                        if (imageTitle != NULL && imageTitle[0] != '\0' && [output length] > objectStart) {
                            [output addAttribute:NSToolTipAttributeName
                                           value:[NSString stringWithUTF8String:imageTitle]
                                           range:NSMakeRange(objectStart, [output length] - objectStart)];
                        }
                        OMTagAppendedObject(output,
                                            objectStart,
                                            OMRenderedObjectKindImage,
                                            OMImageMarkdownForNode(child),
                                            nil);
                    } else {
                        OMAppendImageFallbackText(output, child, attributes, renderContext);
                    }
                }
                break;
            }
            case CMARK_NODE_HTML_INLINE: {
                const char *literal = cmark_node_get_literal(child);
                OMAppendHTMLLiteral(literal, output, attributes, NO, theme, scale, renderContext);
                break;
            }
            case CMARK_NODE_CUSTOM_INLINE: {
                const char *literal = cmark_node_get_literal(child);
                if (literal != NULL) {
                    OMAppendHTMLLiteral(literal, output, attributes, NO, theme, scale, renderContext);
                } else {
                    OMRenderInlines(child, theme, output, attributes, scale, renderContext);
                }
                break;
            }
            default:
                OMRenderInlines(child, theme, output, attributes, scale, renderContext);
                break;
        }
        child = cmark_node_next(child);
    }
}

@end
