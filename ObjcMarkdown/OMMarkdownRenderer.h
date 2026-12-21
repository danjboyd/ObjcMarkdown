// ObjcMarkdown
// SPDX-License-Identifier: LGPL-2.1-or-later

#import <Foundation/Foundation.h>
#import "OMExport.h"
#import <AppKit/AppKit.h>
#import "OMMarkdownParsingOptions.h"

@class OMTheme;

OM_EXPORT NSString * const OMMarkdownRendererMathArtifactsDidWarmNotification;
OM_EXPORT NSString * const OMMarkdownRendererRemoteImagesDidWarmNotification;
OM_EXPORT NSString * const OMMarkdownRendererAnchorSourceStartLineKey;
OM_EXPORT NSString * const OMMarkdownRendererAnchorSourceEndLineKey;
OM_EXPORT NSString * const OMMarkdownRendererAnchorTargetStartKey;
OM_EXPORT NSString * const OMMarkdownRendererAnchorTargetLengthKey;
OM_EXPORT NSString * const OMMarkdownRendererAnchorBlockIDKey;

// YES if raw Markdown prose (a paragraph, a heading, a table) has a $...$ or
// $$...$$ formula by the renderer's delimiter rules (code spans skipped).
OM_EXPORT BOOL OMMarkdownTextContainsMath(NSString *raw);

// The Markdown with each $...$ and $$...$$ formula replaced by readable
// text (superscripts and symbols as Unicode, as the renderer shows math it
// can't draw), for readers that show TeX as it is: mail, chats.
OM_EXPORT NSString *OMMarkdownWithReadableMath(NSString *markdown);

// The Markdown with each $...$ and $$...$$ formula replaced by a token of
// letters and digits, which an HTML renderer keeps as text. The tokens share
// a prefix found nowhere in markdown or avoid (pass the HTML the Markdown
// renders to, which may spell text through entities), so replacing them
// later never touches the document's own words. Each formula is added to
// formulas as [formula, NSNumber display, token]. For pages that put
// typeset math back in place of the tokens (printing on Windows, #364).
OM_EXPORT NSString *OMMarkdownWithMathPlaceholders(NSString *markdown, NSString *avoid, NSMutableArray *formulas);

// A formula typeset by the bundled TeX, in black, as PNG bytes at dpi; nil
// when TeX isn't available. Windows only for now (nil elsewhere).
OM_EXPORT NSData *OMMathPNGDataForFormula(NSString *formula, BOOL display, NSInteger dpi);

// Where the renderer looks for its external tools (latex, dvisvgm,
// tree-sitter), in order: the directories of pathValue (a PATH), then where
// the platform's installers put them, which an app opened from the Finder
// has no PATH to (macOS: MacTeX, Homebrew, MacPorts).
OM_EXPORT NSArray *OMExecutableSearchDirectories(NSString *pathValue);

// Copies straight-alpha BGRA pixels (GDI+'s 32bppARGB, the Windows math
// PNGs) into premultiplied RGBA, the layout NSBitmapImageRep assumes without
// NSAlphaNonpremultipliedBitmapFormat. Copied straight, a transparent white
// pixel draws as opaque white: invisible on a light page, a white patch on a
// dark one (#324).
OM_EXPORT void OMMathPremultipliedRGBAFromBGRA(const unsigned char *source,
                                               NSInteger sourceStride,
                                               unsigned char *destination,
                                               NSInteger destinationStride,
                                               NSUInteger width,
                                               NSUInteger height);

// dvipng's -fg colour ("rgb 0.902 0.929 0.953") for a math ink "#rrggbb",
// or nil if inkHex isn't one.
OM_EXPORT NSString *OMMathDvipngColorSpec(NSString *inkHex);

// Keys in the dictionaries returned by -headings.
OM_EXPORT NSString * const OMMarkdownRendererHeadingLevelKey;       // NSNumber, 1-6
OM_EXPORT NSString * const OMMarkdownRendererHeadingTitleKey;       // NSString, plain text
OM_EXPORT NSString * const OMMarkdownRendererHeadingAnchorKey;      // NSString, GitHub-style slug
OM_EXPORT NSString * const OMMarkdownRendererHeadingRangeKey;       // NSValue, heading text in the rendered string
OM_EXPORT NSString * const OMMarkdownRendererHeadingSourceLineKey;  // NSNumber, 1-based
// Attribute on each heading's text: its anchor slug (the target of "#slug" links).
OM_EXPORT NSString * const OMMarkdownRendererHeadingAnchorAttributeName;
// Attribute marking a footnote anchor (the target of "#fn-label" and
// "#fnref-label" links): "fn-label" on the note's first character,
// "fnref-label" on its first reference, then "fnref-label-2" ...
OM_EXPORT NSString * const OMMarkdownRendererFootnoteAnchorAttributeName;
// Attribute on a GitHub alert quote ("> [!NOTE]" ...): the NSColor for its bar.
OM_EXPORT NSString * const OMMarkdownRendererBlockquoteColorAttributeName;
// Formula source on styled-text display math, for preview Copy controls.
OM_EXPORT NSString * const OMMarkdownRendererDisplayMathSourceAttributeName;
// With marksMarkdownStructure on, every run of the rendered text carries
// this attribute: an opaque object recording the Markdown it came from
// (emphasis, links, code, the enclosing block, list item and quote).
OM_EXPORT NSString * const OMMarkdownRendererStructureAttributeName;

// The Markdown for range of text. Text rendered with marksMarkdownStructure
// on is written back as Markdown: a range that starts or ends inside
// emphasis, a link, a list item or a code block still gives valid Markdown
// for the part selected (a table is written whole). Text without the
// attribute (added by the app) is copied as it is, set apart by blank
// lines. Reads only attributes, so it works on rendered text copied into
// a larger string, with fonts and paragraph styles changed, as long as the
// attribute is kept.
OM_EXPORT NSString *OMMarkdownForAttributedStringRange(NSAttributedString *text, NSRange range);

// Keys in the dictionaries returned by -taskItems.
OM_EXPORT NSString * const OMMarkdownRendererTaskItemCheckedKey;         // NSNumber, BOOL
OM_EXPORT NSString * const OMMarkdownRendererTaskItemSourceLineKey;      // NSNumber, 1-based
// NSNumber: the index in the rendered markdown of the character between the
// item's brackets (" ", "x" or "X"), the one to replace to toggle it.
OM_EXPORT NSString * const OMMarkdownRendererTaskItemSourceLocationKey;
// Attribute (@YES) on the box of each item in -taskItems: the n-th box that
// carries it is the n-th item.
OM_EXPORT NSString * const OMMarkdownRendererTaskItemAttributeName;

// Keys in the dictionaries returned by -diagramBlocks.
OM_EXPORT NSString * const OMMarkdownRendererDiagramRangeKey;
OM_EXPORT NSString * const OMMarkdownRendererDiagramSourceKey;

// The cell of a rendered picture. It draws a copy scaled once to its
// displayed size; -fullImage reads the picture again at full size (for
// copying), or returns the displayed copy if it can't.
@interface OMImageAttachmentCell : NSTextAttachmentCell
{
    NSURL *_sourceURL;
}
- (instancetype)initImageCell:(NSImage *)image sourceURL:(NSURL *)sourceURL;
- (NSImage *)fullImage;
@end

@interface OMMarkdownRenderer : NSObject

// Safe to call from any thread. Rendering touches process-global AppKit text
// state, so calls serialise against every other renderer in the process.
- (NSAttributedString *)attributedStringFromMarkdown:(NSString *)markdown;
- (instancetype)initWithTheme:(OMTheme *)theme;
- (instancetype)initWithTheme:(OMTheme *)theme parsingOptions:(OMMarkdownParsingOptions *)parsingOptions;
// Resolved local image dependencies, including files that do not yet exist.
+ (NSArray *)localImageURLsInMarkdown:(NSString *)markdown baseURL:(NSURL *)baseURL;
// Drops every cached render of formula, so the next render runs LaTeX again.
+ (void)invalidateCachedMathForFormula:(NSString *)formula;
// GitHub's anchor slug for a heading title, before de-duplication: lowercase,
// letters/marks/numbers/"_"/"-"/spaces kept, spaces turned into "-".
+ (NSString *)anchorSlugForHeadingTitle:(NSString *)title;
// The headings of markdown as -headings lists them after a render (same
// levels, titles, anchors and source lines), found by parsing only. Their
// range in a rendered string is unknown: {NSNotFound, 0}.
+ (NSArray *)headingsInMarkdown:(NSString *)markdown;
// The colours and fonts rendered with; may be changed between renders.
@property (nonatomic, retain) OMTheme *theme;
@property (nonatomic, assign) CGFloat zoomScale;
@property (nonatomic, assign) CGFloat layoutWidth;
@property (nonatomic, assign) BOOL allowTableHorizontalOverflow;
@property (nonatomic, assign) BOOL asynchronousMathGenerationEnabled;
@property (nonatomic, retain) OMMarkdownParsingOptions *parsingOptions;
- (NSColor *)backgroundColor;
@property (nonatomic, readonly) NSArray *codeBlockRanges;
@property (nonatomic, readonly) NSArray *blockquoteRanges;
@property (nonatomic, readonly) NSArray *blockAnchors;
// One dictionary per drawn diagram: its range in the rendered string, and the
// mermaid source it was drawn from. Diagrams are deliberately absent from
// -codeBlockRanges so that no code background is painted behind them.
@property (nonatomic, readonly) NSArray *diagramBlocks;
// One dictionary per heading, in document order (keys above). Repeated slugs
// get "-1", "-2" ... as on GitHub.
@property (nonatomic, readonly) NSArray *headings;
// One dictionary per GitHub task item ("- [ ]", "- [x]"), in document order
// (keys above): the items whose "[ ]" was found where the parser put the
// item, so toggling one changes exactly its own brackets.
@property (nonatomic, readonly) NSArray *taskItems;
// When YES, the task boxes also show a pointing hand (NSCursorAttributeName),
// for a view where clicking a box toggles it. NO by default.
@property (nonatomic, assign) BOOL interactiveTaskItems;
// When YES, the rendered text carries OMMarkdownRendererStructureAttributeName
// for OMMarkdownForAttributedStringRange() ("Copy as Markdown"). It changes
// nothing that is shown. NO by default.
@property (nonatomic, assign) BOOL marksMarkdownStructure;
// When YES, each render also lists the Markdown's blocks as the viewer's
// preview sync describes them, from the render's own parse, so the sync
// needn't parse the document again (#346). NO by default.
@property (nonatomic, assign) BOOL collectsSourceBlockDescriptors;
// One dictionary per paragraph, heading, code block, thematic break, quote,
// list, item, table and footnote definition, in document order:
// OMMarkdownRendererAnchorSourceStartLineKey, ...SourceEndLineKey and
// ...BlockIDKey. Nil when the last render didn't collect them, parsed with
// other than the default cmark options, or blanked front matter (the sync
// parses the text as it is).
@property (nonatomic, readonly) NSArray *sourceBlockDescriptors;

@end
