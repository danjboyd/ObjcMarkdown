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

// A block quote, list item or footnote enclosing blocks. One object per
// container per render: blocks of the same item share it.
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
    id list;                  // list item: one object per list, shared by its items
}
@end

// A leaf block (paragraph, heading, code block ...): one object per block per
// render, so runs of the same block can be told from the next one.
@interface OMMarkdownBlock : NSObject
{
@public
    OMMarkdownBlockKind kind;
    NSInteger headingLevel;
    NSString *info;          // code block: the fence's info string
    NSString *literal;       // HTML block: its source
    NSArray *containers;     // OMMarkdownContainer, outermost first
}
@end

// The value of OMMarkdownRendererStructureAttributeName. Immutable once set
// on text; the renderer makes a new one for each change.
@interface OMMarkdownStructure : NSObject
{
@public
    OMMarkdownInlineMarks marks;
    NSString *linkDestination;
    NSString *linkTitle;
    // Markdown written instead of the run's text, once for each run of the
    // same object (a footnote reference, an image or formula shown as text).
    NSString *verbatim;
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
void OMStructureSetVerbatim(NSMutableDictionary *attributes, NSString *markdown);
void OMStructureSetDecoration(NSMutableDictionary *attributes);
// Gives every run in range the block (keeping its inline marks).
void OMStructureMarkBlock(NSMutableAttributedString *output, NSRange range, OMMarkdownBlock *block);
// After a render: text that is in no block (list markers, gaps between
// lists, alert titles) is marked as decoration.
void OMStructureMarkRemainingAsDecoration(NSMutableAttributedString *output);

#if defined(__GNUC__) && !defined(_WIN32)
#pragma GCC visibility pop
#endif
