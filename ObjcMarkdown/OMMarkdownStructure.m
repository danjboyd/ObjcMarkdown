// ObjcMarkdown
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "OMMarkdownStructure.h"
#import "OMMarkdownRenderer.h"
#import "OMRenderedObject.h"
#import "OMTextTable.h"

NSString * const OMMarkdownRendererStructureAttributeName = @"OMMarkdownRendererStructure";

@implementation OMMarkdownContainer

- (void)dealloc
{
    [alertKind release];
    [label release];
    [list release];
    [super dealloc];
}

@end

@implementation OMMarkdownBlock

- (void)dealloc
{
    [info release];
    [literal release];
    [containers release];
    [super dealloc];
}

@end

@implementation OMMarkdownStructure

- (OMMarkdownStructure *)structureByCopying
{
    OMMarkdownStructure *copy = [[[OMMarkdownStructure alloc] init] autorelease];
    copy->marks = marks;
    copy->linkDestination = [linkDestination retain];
    copy->linkTitle = [linkTitle retain];
    copy->verbatim = [verbatim retain];
    copy->decoration = decoration;
    copy->block = [block retain];
    return copy;
}

- (void)dealloc
{
    [linkDestination release];
    [linkTitle release];
    [verbatim release];
    [block release];
    [super dealloc];
}

@end

static OMMarkdownStructure *OMStructureCopyIn(NSDictionary *attributes)
{
    OMMarkdownStructure *current = [attributes objectForKey:OMMarkdownRendererStructureAttributeName];
    return current != nil ? [current structureByCopying] : [[[OMMarkdownStructure alloc] init] autorelease];
}

void OMStructureAddInlineMarks(NSMutableDictionary *attributes, OMMarkdownInlineMarks marks)
{
    OMMarkdownStructure *structure = OMStructureCopyIn(attributes);
    structure->marks |= marks;
    [attributes setObject:structure forKey:OMMarkdownRendererStructureAttributeName];
}

void OMStructureSetLink(NSMutableDictionary *attributes, NSString *destination, NSString *title)
{
    OMMarkdownStructure *structure = OMStructureCopyIn(attributes);
    [structure->linkDestination release];
    structure->linkDestination = [(destination != nil ? destination : @"") copy];
    [structure->linkTitle release];
    structure->linkTitle = [title length] > 0 ? [title copy] : nil;
    [attributes setObject:structure forKey:OMMarkdownRendererStructureAttributeName];
}

void OMStructureSetVerbatim(NSMutableDictionary *attributes, NSString *markdown)
{
    OMMarkdownStructure *structure = OMStructureCopyIn(attributes);
    [structure->verbatim release];
    // A new string object each time: runs of the same verbatim are written once.
    structure->verbatim = [[NSString alloc] initWithString:(markdown != nil ? markdown : @"")];
    [attributes setObject:structure forKey:OMMarkdownRendererStructureAttributeName];
}

void OMStructureSetDecoration(NSMutableDictionary *attributes)
{
    OMMarkdownStructure *structure = OMStructureCopyIn(attributes);
    structure->decoration = YES;
    [attributes setObject:structure forKey:OMMarkdownRendererStructureAttributeName];
}

void OMStructureMarkBlock(NSMutableAttributedString *output, NSRange range, OMMarkdownBlock *block)
{
    if (range.length == 0 || block == nil) {
        return;
    }
    NSUInteger index = range.location;
    while (index < NSMaxRange(range)) {
        NSRange effective;
        OMMarkdownStructure *current = [output attribute:OMMarkdownRendererStructureAttributeName
                                                 atIndex:index
                                   longestEffectiveRange:&effective
                                                 inRange:NSMakeRange(index, NSMaxRange(range) - index)];
        OMMarkdownStructure *structure = current != nil ? [current structureByCopying]
                                                        : [[[OMMarkdownStructure alloc] init] autorelease];
        if (structure->block == nil) {
            structure->block = [block retain];
            [output addAttribute:OMMarkdownRendererStructureAttributeName value:structure range:effective];
        }
        index = NSMaxRange(effective);
    }
}

void OMStructureMarkRemainingAsDecoration(NSMutableAttributedString *output)
{
    OMMarkdownStructure *decoration = nil;
    NSUInteger index = 0;
    NSUInteger length = [output length];
    while (index < length) {
        NSRange effective;
        OMMarkdownStructure *current = [output attribute:OMMarkdownRendererStructureAttributeName
                                                 atIndex:index
                                   longestEffectiveRange:&effective
                                                 inRange:NSMakeRange(index, length - index)];
        if (current == nil) {
            if (decoration == nil) {
                decoration = [[[OMMarkdownStructure alloc] init] autorelease];
                decoration->decoration = YES;
            }
            [output addAttribute:OMMarkdownRendererStructureAttributeName value:decoration range:effective];
        } else if (current->block == nil && !current->decoration) {
            // Inline text outside any block (it shouldn't happen): keep it as
            // a paragraph of its own rather than drop it.
            OMMarkdownBlock *block = [[[OMMarkdownBlock alloc] init] autorelease];
            block->kind = OMMarkdownBlockParagraph;
            block->containers = [[NSArray alloc] init];
            OMStructureMarkBlock(output, effective, block);
        }
        index = NSMaxRange(effective);
    }
}

#pragma mark - Writing Markdown

// A piece of inline content: text with marks, or Markdown written as it is.
@interface OMMarkdownAtom : NSObject
{
@public
    NSMutableString *text;
    BOOL verbatim;
    BOOL hardBreaks;          // "\n" in text is a hard line break
    OMMarkdownInlineMarks marks;
    NSString *linkDestination;
    NSString *linkTitle;
}
@end

@implementation OMMarkdownAtom

- (void)dealloc
{
    [text release];
    [linkDestination release];
    [linkTitle release];
    [super dealloc];
}

- (BOOL)hasSameMarksAs:(OMMarkdownAtom *)other
{
    if (marks != other->marks) {
        return NO;
    }
    if ((linkDestination == nil) != (other->linkDestination == nil)) {
        return NO;
    }
    if (linkDestination != nil &&
        (![linkDestination isEqualToString:other->linkDestination] ||
         !((linkTitle == nil && other->linkTitle == nil) ||
           (linkTitle != nil && [linkTitle isEqualToString:other->linkTitle])))) {
        return NO;
    }
    return YES;
}

@end

static OMMarkdownAtom *OMNewAtom(NSString *text, OMMarkdownStructure *structure, BOOL verbatim)
{
    OMMarkdownAtom *atom = [[[OMMarkdownAtom alloc] init] autorelease];
    atom->text = [text mutableCopy];
    atom->verbatim = verbatim;
    if (structure != nil) {
        atom->marks = structure->marks;
        atom->linkDestination = [structure->linkDestination copy];
        atom->linkTitle = [structure->linkTitle copy];
    }
    return atom;
}

static BOOL OMIsSpaceCharacter(unichar c)
{
    return c == ' ' || c == '\t' || c == 0x00A0;
}

static BOOL OMIsWordCharacter(unichar c)
{
    return [[NSCharacterSet alphanumericCharacterSet] characterIsMember:c];
}

// Text as Markdown that reads back as the same text.
static void OMAppendEscapedText(NSMutableString *out, NSString *text, BOOL hardBreaks)
{
    NSUInteger length = [text length];
    NSUInteger i = 0;
    for (; i < length; i++) {
        unichar c = [text characterAtIndex:i];
        BOOL lineStart = ([out length] == 0 || [out characterAtIndex:[out length] - 1] == '\n');
        if (c == '\n') {
            if (hardBreaks) {
                [out appendString:@"\\"];
            }
            [out appendString:@"\n"];
            continue;
        }
        BOOL escape = NO;
        switch (c) {
            case '\\': case '`': case '*': case '[': case ']': case '<': case '~': case '$':
                escape = YES;
                break;
            case '_': {
                // Inside a word an underscore never emphasises.
                unichar before = i > 0 ? [text characterAtIndex:i - 1] : ' ';
                unichar after = i + 1 < length ? [text characterAtIndex:i + 1] : ' ';
                escape = !(OMIsWordCharacter(before) && OMIsWordCharacter(after));
                break;
            }
            case '#': case '>': case '+': case '-': case '=':
                escape = lineStart;
                break;
            case '.': case ')': {
                // "1." at a line's start would start a list.
                NSUInteger lineBegin = [out length];
                while (lineBegin > 0 && [out characterAtIndex:lineBegin - 1] != '\n') {
                    lineBegin -= 1;
                }
                NSString *line = [out substringFromIndex:lineBegin];
                escape = ([line length] > 0 &&
                          [[line stringByTrimmingCharactersInSet:[NSCharacterSet decimalDigitCharacterSet]] length] == 0);
                break;
            }
            default:
                break;
        }
        if (escape) {
            [out appendString:@"\\"];
        }
        [out appendFormat:@"%C", c];
    }
}

static NSString *OMCodeSpan(NSString *code)
{
    NSUInteger longest = 0;
    NSUInteger run = 0;
    NSUInteger i = 0;
    for (; i < [code length]; i++) {
        if ([code characterAtIndex:i] == '`') {
            run += 1;
            longest = MAX(longest, run);
        } else {
            run = 0;
        }
    }
    NSString *fence = [@"" stringByPaddingToLength:longest + 1 withString:@"`" startingAtIndex:0];
    BOOL pad = ([code length] > 0 &&
                ([code hasPrefix:@"`"] || [code hasSuffix:@"`"] ||
                 ([code hasPrefix:@" "] && [code hasSuffix:@" "] &&
                  [[code stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length] > 0)));
    return [NSString stringWithFormat:(pad ? @"%@ %@ %@" : @"%@%@%@"), fence, code, fence];
}

static BOOL OMSameLink(OMMarkdownAtom *a, OMMarkdownAtom *b)
{
    if (a == nil || b == nil || a->linkDestination == nil || b->linkDestination == nil) {
        return NO;
    }
    if (![a->linkDestination isEqualToString:b->linkDestination]) {
        return NO;
    }
    return (a->linkTitle == nil && b->linkTitle == nil) ||
           (a->linkTitle != nil && b->linkTitle != nil && [a->linkTitle isEqualToString:b->linkTitle]);
}

// The marks an atom opens, outermost first: a link, then strong, emphasis,
// strikethrough, code.
static NSArray *OMMarkStack(OMMarkdownAtom *atom)
{
    NSMutableArray *stack = [NSMutableArray array];
    if (atom->linkDestination != nil) {
        [stack addObject:@"link"];
    }
    if (atom->marks & OMMarkdownInlineStrong) {
        [stack addObject:@"**"];
    }
    if (atom->marks & OMMarkdownInlineEmphasis) {
        [stack addObject:@"*"];
    }
    if (atom->marks & OMMarkdownInlineStrikethrough) {
        [stack addObject:@"~~"];
    }
    return stack;
}

static NSString *OMLinkClose(NSString *destination, NSString *title)
{
    NSString *dest = destination;
    NSRange space = [dest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" ()<>"]];
    if (space.location != NSNotFound || [dest length] == 0) {
        dest = [NSString stringWithFormat:@"<%@>", dest];
    }
    if ([title length] > 0) {
        NSString *quoted = [title stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        return [NSString stringWithFormat:@"](%@ \"%@\")", dest, quoted];
    }
    return [NSString stringWithFormat:@"](%@)", dest];
}

// Inline atoms as Markdown, delimiters opened and closed around each run.
static NSString *OMInlineMarkdown(NSArray *atoms)
{
    // Join neighbours with the same marks, so a code span or emphasis is
    // written once.
    NSMutableArray *merged = [NSMutableArray array];
    for (OMMarkdownAtom *atom in atoms) {
        OMMarkdownAtom *last = [merged lastObject];
        if (last != nil && !last->verbatim && !atom->verbatim &&
            last->hardBreaks == atom->hardBreaks && [last hasSameMarksAs:atom]) {
            [last->text appendString:atom->text];
        } else if ([atom->text length] > 0) {
            [merged addObject:atom];
        }
    }

    // "** bold**" doesn't emphasise: spaces at the edge of a span go
    // outside it (only where the neighbour doesn't carry the span on).
    NSMutableArray *split = [NSMutableArray array];
    OMMarkdownInlineMarks spanMarks = OMMarkdownInlineStrong | OMMarkdownInlineEmphasis | OMMarkdownInlineStrikethrough;
    NSUInteger index = 0;
    for (; index < [merged count]; index++) {
        OMMarkdownAtom *atom = [merged objectAtIndex:index];
        if (atom->verbatim || (atom->marks & spanMarks) == 0 || (atom->marks & OMMarkdownInlineCode)) {
            [split addObject:atom];
            continue;
        }
        OMMarkdownAtom *before = index > 0 ? [merged objectAtIndex:index - 1] : nil;
        OMMarkdownAtom *after = index + 1 < [merged count] ? [merged objectAtIndex:index + 1] : nil;
        OMMarkdownInlineMarks leadDrop = atom->marks & spanMarks & ~(before != nil ? before->marks : 0);
        OMMarkdownInlineMarks trailDrop = atom->marks & spanMarks & ~(after != nil ? after->marks : 0);
        NSString *text = atom->text;
        NSUInteger start = 0;
        NSUInteger end = [text length];
        if (leadDrop != 0) {
            while (start < end && (OMIsSpaceCharacter([text characterAtIndex:start]) || [text characterAtIndex:start] == '\n')) {
                start += 1;
            }
        }
        if (trailDrop != 0) {
            while (end > start && (OMIsSpaceCharacter([text characterAtIndex:end - 1]) || [text characterAtIndex:end - 1] == '\n')) {
                end -= 1;
            }
        }
        OMMarkdownInlineMarks pieceMarks[3] = { atom->marks & ~leadDrop, atom->marks, atom->marks & ~trailDrop };
        NSRange pieceRanges[3] = { NSMakeRange(0, start), NSMakeRange(start, end - start), NSMakeRange(end, [text length] - end) };
        NSUInteger piece = 0;
        for (; piece < 3; piece++) {
            if (pieceRanges[piece].length == 0) {
                continue;
            }
            OMMarkdownAtom *part = OMNewAtom([text substringWithRange:pieceRanges[piece]], nil, NO);
            part->marks = pieceMarks[piece];
            part->linkDestination = [atom->linkDestination copy];
            part->linkTitle = [atom->linkTitle copy];
            part->hardBreaks = atom->hardBreaks;
            [split addObject:part];
        }
    }

    NSMutableString *out = [NSMutableString string];
    NSMutableArray *open = [NSMutableArray array];
    OMMarkdownAtom *openLink = nil;
    for (OMMarkdownAtom *atom in split) {
        NSArray *wanted = OMMarkStack(atom);
        // Marks still wanted stay open, in the order they were opened; the
        // first that isn't closes, with everything opened after it.
        NSUInteger keep = 0;
        while (keep < [open count]) {
            NSString *mark = [open objectAtIndex:keep];
            if (![wanted containsObject:mark] ||
                ([mark isEqualToString:@"link"] && !OMSameLink(openLink, atom))) {
                break;
            }
            keep += 1;
        }
        while ([open count] > keep) {
            NSString *mark = [open lastObject];
            if ([mark isEqualToString:@"link"]) {
                [out appendString:OMLinkClose(openLink->linkDestination, openLink->linkTitle)];
                openLink = nil;
            } else {
                [out appendString:mark];
            }
            [open removeLastObject];
        }
        for (NSString *mark in wanted) {
            if ([open containsObject:mark]) {
                continue;
            }
            if ([mark isEqualToString:@"link"]) {
                [out appendString:@"["];
                openLink = atom;
            } else {
                [out appendString:mark];
            }
            [open addObject:mark];
        }
        if (atom->verbatim) {
            [out appendString:atom->text];
        } else if (atom->marks & OMMarkdownInlineCode) {
            [out appendString:OMCodeSpan(atom->text)];
        } else {
            OMAppendEscapedText(out, atom->text, atom->hardBreaks);
        }
    }
    while ([open count] > 0) {
        NSString *mark = [open lastObject];
        if ([mark isEqualToString:@"link"]) {
            [out appendString:OMLinkClose(openLink->linkDestination, openLink->linkTitle)];
        } else {
            [out appendString:mark];
        }
        [open removeLastObject];
    }
    return out;
}

// The selected part of one block (or of text from elsewhere).
@interface OMMarkdownGroup : NSObject
{
@public
    OMMarkdownBlock *block;     // nil: text that isn't from a render
    NSMutableArray *atoms;      // inline content
    NSMutableString *plain;     // the text as shown
    NSMutableArray *objects;    // tables met in the block, in order
}
@end

@implementation OMMarkdownGroup

- (instancetype)init
{
    self = [super init];
    if (self) {
        atoms = [[NSMutableArray alloc] init];
        plain = [[NSMutableString alloc] init];
        objects = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [block release];
    [atoms release];
    [plain release];
    [objects release];
    [super dealloc];
}

@end

static NSString *OMTrimmedNewlines(NSString *text)
{
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
}

static NSString *OMContainerFirstPrefix(OMMarkdownContainer *container)
{
    switch (container->kind) {
        case OMMarkdownContainerQuote:
            return @"> ";
        case OMMarkdownContainerFootnote:
            return [NSString stringWithFormat:@"[^%@]: ", container->label];
        case OMMarkdownContainerListItem: {
            NSString *marker = container->ordered
                ? [NSString stringWithFormat:@"%ld%C ", (long)container->number, container->delimiter]
                : @"- ";
            if (container->task == OMMarkdownTaskChecked) {
                return [marker stringByAppendingString:@"[x] "];
            }
            if (container->task == OMMarkdownTaskUnchecked) {
                return [marker stringByAppendingString:@"[ ] "];
            }
            return marker;
        }
    }
    return @"";
}

static NSString *OMContainerContinuationPrefix(OMMarkdownContainer *container)
{
    switch (container->kind) {
        case OMMarkdownContainerQuote:
            return @"> ";
        case OMMarkdownContainerFootnote:
            return @"    ";
        case OMMarkdownContainerListItem: {
            NSUInteger width = container->ordered
                ? [[NSString stringWithFormat:@"%ld%C ", (long)container->number, container->delimiter] length]
                : 2;
            return [@"" stringByPaddingToLength:width withString:@" " startingAtIndex:0];
        }
    }
    return @"";
}

// Writes lines inside containers: a container's first prefix (a list
// marker) on the first line written in it, its continuation after that.
static void OMAppendLines(NSMutableString *out,
                          NSArray *lines,
                          NSArray *containers,
                          NSMutableSet *started,
                          NSSet *elided)
{
    NSUInteger index = 0;
    for (NSString *line in lines) {
        if (index > 0 || ([out length] > 0 && ![out hasSuffix:@"\n"])) {
            [out appendString:@"\n"];
        }
        NSMutableString *prefix = [NSMutableString string];
        for (OMMarkdownContainer *container in containers) {
            NSValue *key = [NSValue valueWithNonretainedObject:container];
            if ([elided containsObject:key]) {
                continue;
            }
            if (![started containsObject:key]) {
                [prefix appendString:OMContainerFirstPrefix(container)];
                [started addObject:key];
            } else {
                [prefix appendString:OMContainerContinuationPrefix(container)];
            }
        }
        NSString *full = [prefix stringByAppendingString:line];
        if ([line length] == 0) {
            NSUInteger end = [full length];
            while (end > 0 && [full characterAtIndex:end - 1] == ' ') {
                end -= 1;
            }
            full = [full substringToIndex:end];
        }
        [out appendString:full];
        index += 1;
    }
}

static OMMarkdownContainer *OMInnermostItem(OMMarkdownBlock *block)
{
    NSEnumerator *reverse = [block->containers reverseObjectEnumerator];
    OMMarkdownContainer *container;
    while ((container = [reverse nextObject]) != nil) {
        if (container->kind == OMMarkdownContainerListItem) {
            return container;
        }
    }
    return nil;
}

// Drops newlines and spaces at the ends of the content: a block's gap, the
// space before a footnote's link back.
static NSArray *OMTrimmedAtoms(NSArray *atoms)
{
    NSMutableArray *trimmed = [NSMutableArray arrayWithArray:atoms];
    NSCharacterSet *edge = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while ([trimmed count] > 0) {
        OMMarkdownAtom *first = [trimmed objectAtIndex:0];
        if (first->verbatim) {
            break;
        }
        NSUInteger start = 0;
        while (start < [first->text length] && [edge characterIsMember:[first->text characterAtIndex:start]]) {
            start += 1;
        }
        if (start < [first->text length]) {
            [first->text deleteCharactersInRange:NSMakeRange(0, start)];
            break;
        }
        [trimmed removeObjectAtIndex:0];
    }
    while ([trimmed count] > 0) {
        OMMarkdownAtom *last = [trimmed lastObject];
        if (last->verbatim) {
            break;
        }
        NSUInteger end = [last->text length];
        while (end > 0 && [edge characterIsMember:[last->text characterAtIndex:end - 1]]) {
            end -= 1;
        }
        if (end > 0) {
            [last->text deleteCharactersInRange:NSMakeRange(end, [last->text length] - end)];
            break;
        }
        [trimmed removeLastObject];
    }
    return trimmed;
}

// YES if the two blocks are in items of the same list (or of lists nested
// in one another's items): their items follow on without a blank line.
static BOOL OMBlocksShareList(OMMarkdownBlock *a, OMMarkdownBlock *b)
{
    for (OMMarkdownContainer *x in a->containers) {
        if (x->kind != OMMarkdownContainerListItem) {
            continue;
        }
        for (OMMarkdownContainer *y in b->containers) {
            if (y->kind == OMMarkdownContainerListItem && y->list == x->list) {
                return YES;
            }
        }
    }
    return NO;
}

static NSString *OMBlockBody(OMMarkdownGroup *group)
{
    OMMarkdownBlock *block = group->block;
    switch (block->kind) {
        case OMMarkdownBlockThematicBreak:
            return @"---";
        case OMMarkdownBlockHTML:
            return OMTrimmedNewlines(block->literal != nil ? block->literal : group->plain);
        case OMMarkdownBlockTable: {
            if ([group->objects count] > 0) {
                return [group->objects componentsJoinedByString:@"\n\n"];
            }
            return OMInlineMarkdown(OMTrimmedAtoms(group->atoms));
        }
        case OMMarkdownBlockCode: {
            // A diagram is its own Markdown, fence and all.
            BOOL onlyObjects = [group->atoms count] > 0;
            for (OMMarkdownAtom *atom in group->atoms) {
                if (!atom->verbatim && [OMTrimmedNewlines(atom->text) length] > 0) {
                    onlyObjects = NO;
                }
            }
            if (onlyObjects) {
                return OMInlineMarkdown(OMTrimmedAtoms(group->atoms));
            }
            NSMutableString *code = [NSMutableString string];
            for (OMMarkdownAtom *atom in group->atoms) {
                [code appendString:atom->text];
            }
            while ([code hasSuffix:@"\n"]) {
                [code deleteCharactersInRange:NSMakeRange([code length] - 1, 1)];
            }
            NSUInteger fenceLength = 3;
            NSArray *lines = [code componentsSeparatedByString:@"\n"];
            for (NSString *line in lines) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                NSUInteger run = 0;
                while (run < [trimmed length] && [trimmed characterAtIndex:run] == '`') {
                    run += 1;
                }
                if (run >= fenceLength) {
                    fenceLength = run + 1;
                }
            }
            NSString *fence = [@"" stringByPaddingToLength:fenceLength withString:@"`" startingAtIndex:0];
            return [NSString stringWithFormat:@"%@%@\n%@\n%@",
                    fence, (block->info != nil ? block->info : @""), code, fence];
        }
        case OMMarkdownBlockHeading: {
            NSString *text = OMInlineMarkdown(OMTrimmedAtoms(group->atoms));
            NSString *hashes = [@"" stringByPaddingToLength:(NSUInteger)MAX(1, MIN(6, block->headingLevel))
                                                 withString:@"#"
                                            startingAtIndex:0];
            return [NSString stringWithFormat:@"%@ %@", hashes, text];
        }
        case OMMarkdownBlockParagraph:
            return OMInlineMarkdown(OMTrimmedAtoms(group->atoms));
    }
    return @"";
}

NSString *OMMarkdownForAttributedStringRange(NSAttributedString *text, NSRange range)
{
    if (text == nil) {
        return @"";
    }
    NSUInteger length = [text length];
    if (range.location > length) {
        return @"";
    }
    if (NSMaxRange(range) > length) {
        range.length = length - range.location;
    }
    NSString *string = [text string];

    // Split the range into groups, one per block met.
    NSMutableArray *groups = [NSMutableArray array];
    OMMarkdownGroup *group = nil;
    id lastVerbatim = nil;
    id lastMath = nil;
    id lastTable = nil;
    // A loop, not -enumerateAttributesInRange:...: GNUstep lacks it.
    NSUInteger cursor = range.location;
    while (cursor < NSMaxRange(range)) {
        NSRange runRange;
        NSDictionary *attrs = [text attributesAtIndex:cursor
                                longestEffectiveRange:&runRange
                                              inRange:NSMakeRange(cursor, NSMaxRange(range) - cursor)];
        cursor = NSMaxRange(runRange);
        OMMarkdownStructure *structure = [attrs objectForKey:OMMarkdownRendererStructureAttributeName];
        if (structure != nil && structure->decoration) {
            continue;
        }
        OMMarkdownBlock *block = structure != nil ? structure->block : nil;
        if (group == nil || group->block != block) {
            group = [[[OMMarkdownGroup alloc] init] autorelease];
            group->block = [block retain];
            [groups addObject:group];
            lastVerbatim = nil;
            lastMath = nil;
            lastTable = nil;
        }
        NSString *runText = [string substringWithRange:runRange];
        [group->plain appendString:runText];
        if (block == nil) {
            continue;
        }

        OMTextTable *table = [attrs objectForKey:OMTextTableAttributeName];
        OMRenderedObject *object = [attrs objectForKey:OMRenderedObjectAttributeName];
        if (block->kind == OMMarkdownBlockTable) {
            NSString *tableMarkdown = nil;
            id identity = nil;
            if (table != nil && [table markdown] != nil) {
                tableMarkdown = [table markdown];
                identity = table;
            } else if (object != nil && [object kind] == OMRenderedObjectKindTable) {
                tableMarkdown = [object markdown];
                identity = object;
            }
            if (tableMarkdown != nil) {
                if (identity != lastTable) {
                    [group->objects addObject:OMTrimmedNewlines(tableMarkdown)];
                    lastTable = identity;
                }
                continue;
            }
        }
        if (structure->verbatim != nil) {
            if (structure->verbatim != lastVerbatim) {
                [group->atoms addObject:OMNewAtom(structure->verbatim, structure, YES)];
                lastVerbatim = structure->verbatim;
            }
            continue;
        }
        lastVerbatim = nil;
        NSString *mathSource = [attrs objectForKey:OMMarkdownRendererDisplayMathSourceAttributeName];
        if (mathSource != nil) {
            if (mathSource != lastMath) {
                [group->atoms addObject:OMNewAtom([NSString stringWithFormat:@"$$%@$$", mathSource], structure, YES)];
                lastMath = mathSource;
            }
            continue;
        }
        lastMath = nil;
        if (object != nil) {
            // One attachment character per object.
            NSString *markdown = [object markdown];
            if ([markdown length] > 0) {
                [group->atoms addObject:OMNewAtom(markdown, structure, YES)];
            }
            continue;
        }
        NSString *content = [runText stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"%C", (unichar)NSAttachmentCharacter]
                                                               withString:@""];
        if ([content length] == 0) {
            continue;
        }
        OMMarkdownAtom *atom = OMNewAtom(content, structure, NO);
        atom->hardBreaks = (block->kind == OMMarkdownBlockParagraph || block->kind == OMMarkdownBlockHeading);
        [group->atoms addObject:atom];
    }

    NSMutableString *out = [NSMutableString string];
    NSMutableSet *started = [NSMutableSet set];
    NSMutableSet *elided = [NSMutableSet set];
    OMMarkdownBlock *previous = nil;
    BOOL firstOfRender = YES;
    for (OMMarkdownGroup *current in groups) {
        if (current->block == nil) {
            NSString *foreign = OMTrimmedNewlines(current->plain);
            if ([foreign length] == 0) {
                continue;
            }
            if ([out length] > 0) {
                [out appendString:@"\n\n"];
            }
            [out appendString:foreign];
            previous = nil;
            firstOfRender = YES;
            continue;
        }
        NSString *body = OMBlockBody(current);
        if ([[body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) {
            continue;
        }
        NSArray *containers = current->block->containers;
        if (firstOfRender) {
            // Starting inside a nested list: the outer items' markers
            // aren't in the selection, so the inner item stands alone.
            OMMarkdownContainer *innermost = OMInnermostItem(current->block);
            for (OMMarkdownContainer *container in containers) {
                if (container->kind == OMMarkdownContainerListItem && container != innermost) {
                    [elided addObject:[NSValue valueWithNonretainedObject:container]];
                }
            }
            firstOfRender = NO;
        }

        if ([out length] > 0) {
            OMMarkdownContainer *previousItem = previous != nil ? OMInnermostItem(previous) : nil;
            OMMarkdownContainer *item = OMInnermostItem(current->block);
            if (previousItem != nil && item != nil && item != previousItem && item->tight &&
                OMBlocksShareList(previous, current->block)) {
                [out appendString:@"\n"];
            } else {
                // A blank line, inside the containers both blocks share.
                NSMutableArray *shared = [NSMutableArray array];
                NSUInteger i = 0;
                NSArray *previousContainers = previous != nil ? previous->containers : nil;
                for (; i < [containers count] && i < [previousContainers count]; i++) {
                    if ([containers objectAtIndex:i] != [previousContainers objectAtIndex:i]) {
                        break;
                    }
                    [shared addObject:[containers objectAtIndex:i]];
                }
                [out appendString:@"\n"];
                OMAppendLines(out, [NSArray arrayWithObject:@""], shared, started, elided);
                [out appendString:@"\n"];
            }
        }

        // A GitHub alert's "[!NOTE]" line, the first time into the quote.
        NSUInteger index = 0;
        for (; index < [containers count]; index++) {
            OMMarkdownContainer *container = [containers objectAtIndex:index];
            NSValue *key = [NSValue valueWithNonretainedObject:container];
            if (container->kind == OMMarkdownContainerQuote && container->alertKind != nil &&
                ![started containsObject:key]) {
                OMAppendLines(out,
                              [NSArray arrayWithObject:[NSString stringWithFormat:@"[!%@]", container->alertKind]],
                              [containers subarrayWithRange:NSMakeRange(0, index + 1)],
                              started,
                              elided);
                [out appendString:@"\n"];
            }
        }
        OMAppendLines(out, [body componentsSeparatedByString:@"\n"], containers, started, elided);
        previous = current->block;
    }
    return out;
}
