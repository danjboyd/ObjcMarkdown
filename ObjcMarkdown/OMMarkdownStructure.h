// ObjcMarkdown
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What the renderer records on its output when marksMarkdownStructure is
// on, so OMMarkdownForAttributedStringRange() can write any part of the
// rendered text back as Markdown. Not installed: the attribute's value is
// opaque to apps.

#import <Foundation/Foundation.h>

#if defined(__GNUC__) && !defined(_WIN32)
#pragma GCC visibility push(hidden)
#endif

typedef NS_OPTIONS(NSUInteger, OMMarkdownInlineMarks) {
    OMMarkdownInlineStrong = 1 << 0,
    OMMarkdownInlineEmphasis = 1 << 1,
    OMMarkdownInlineStrikethrough = 1 << 2,
    OMMarkdownInlineCode = 1 << 3
};

typedef NS_ENUM(NSInteger, OMMarkdownBlockKind) {
    OMMarkdownBlockParagraph = 0,
    OMMarkdownBlockHeading,
    OMMarkdownBlockCode,
    OMMarkdownBlockThematicBreak,
    OMMarkdownBlockHTML,
    OMMarkdownBlockTable
};

typedef NS_ENUM(NSInteger, OMMarkdownContainerKind) {
    OMMarkdownContainerQuote = 0,
    OMMarkdownContainerListItem,
    OMMarkdownContainerFootnote
};

typedef NS_ENUM(NSInteger, OMMarkdownTaskState) {
    OMMarkdownTaskNone = 0,
    OMMarkdownTaskUnchecked,
    OMMarkdownTaskChecked
};

// A block quote, list item or footnote enclosing blocks.
//
// These values are equal by content, so renders share them: GNUstep keeps
// every live attribute dictionary in one table hashed by its count, and a
// new value per block and render made each render slower than the last
// while earlier ones stayed alive. Neighbours are told apart by parity
// instead: consecutive blocks, sibling items and consecutive quotes
// alternate it.
@interface OMMarkdownContainer : NSObject
{
@public
    OMMarkdownContainerKind kind;
    NSString *alertKind;      // quote: "NOTE", "TIP" ... for a GitHub alert, else nil
    BOOL ordered;             // list item
    NSInteger number;         // list item: its number in an ordered list
    unichar delimiter;        // list item: '.' or ')'
    BOOL tight;               // list item: its list is tight
    OMMarkdownTaskState task; // list item
    NSString *label;          // footnote
    NSUInteger parity;
}
@end

// A leaf block (paragraph, heading, code block ...). Equal by content;
// parity alternates between consecutive blocks.
@interface OMMarkdownBlock : NSObject
{
@public
    OMMarkdownBlockKind kind;
    NSInteger headingLevel;
    NSString *info;          // code block: the fence's info string
    NSString *literal;       // HTML block: its source
    NSArray *containers;     // OMMarkdownContainer, outermost first
    NSUInteger parity;
}
@end

// The value of OMMarkdownRendererStructureAttributeName. Immutable once set
// on text, and equal by content.
@interface OMMarkdownStructure : NSObject
{
@public
    OMMarkdownInlineMarks marks;
    NSString *linkDestination;
    NSString *linkTitle;
    // Markdown written instead of the run's text, once per run (a footnote
    // reference, an image or formula shown as text).
    NSString *verbatim;
    NSUInteger verbatimParity;
    // Not part of the content: list markers, alert titles, gaps.
    BOOL decoration;
    OMMarkdownBlock *block;
}
- (OMMarkdownStructure *)structureByCopying;
@end

// For the renderer: each changes the structure in a copy of the attributes
// an inline is rendered with.
void OMStructureAddInlineMarks(NSMutableDictionary *attributes, OMMarkdownInlineMarks marks);
void OMStructureSetLink(NSMutableDictionary *attributes, NSString *destination, NSString *title);
// parity alternates between consecutive verbatims, so two the same side by
// side ("[^1][^1]") stay two.
void OMStructureSetVerbatim(NSMutableDictionary *attributes, NSString *markdown, NSUInteger parity);
void OMStructureSetDecoration(NSMutableDictionary *attributes);
// Gives every run in range the block (keeping its inline marks).
void OMStructureMarkBlock(NSMutableAttributedString *output, NSRange range, OMMarkdownBlock *block);
// After a render: text that is in no block (list markers, gaps between
// lists, alert titles) is marked as decoration.
void OMStructureMarkRemainingAsDecoration(NSMutableAttributedString *output);

#if defined(__GNUC__) && !defined(_WIN32)
#pragma GCC visibility pop
#endif
