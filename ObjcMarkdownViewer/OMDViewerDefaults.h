// ObjcMarkdownViewer
// SPDX-License-Identifier: GPL-2.0-or-later

#import <Foundation/Foundation.h>
#import "OMMarkdownRenderer.h"

// User defaults keys for the viewer's settings.
extern NSString * const OMDSourceEditorFontNameDefaultsKey;
extern NSString * const OMDSourceEditorFontSizeDefaultsKey;
extern NSString * const OMDMathRenderingPolicyDefaultsKey;
extern NSString * const OMDDiagramRenderingPolicyDefaultsKey;
extern NSString * const OMDAllowRemoteImagesDefaultsKey;
extern NSString * const OMDSplitSyncModeDefaultsKey;
extern NSString * const OMDWordSelectionModifierShimDefaultsKey;
extern NSString * const OMDSourceSyntaxHighlightingDefaultsKey;
extern NSString * const OMDSourceHighlightHighContrastDefaultsKey;
extern NSString * const OMDSourceHighlightAccentColorDefaultsKey;
extern NSString * const OMDSourceVimKeyBindingsDefaultsKey;
extern NSString * const OMDRendererSyntaxHighlightingDefaultsKey;
extern NSString * const OMDShowFormattingBarDefaultsKey;
extern NSString * const OMDPreviewFullWidthDefaultsKey;
extern NSString * const OMDPreviewColumnCharactersDefaultsKey;
extern NSString * const OMDLayoutDensityDefaultsKey;
extern NSString * const OMDScrollSpeedDefaultsKey;
extern NSString * const OMDExplorerLocalRootPathDefaultsKey;
extern NSString * const OMDExplorerMaxFileSizeMBDefaultsKey;
extern NSString * const OMDExplorerListFontSizeDefaultsKey;
extern NSString * const OMDExplorerShowHiddenFilesDefaultsKey;
extern NSString * const OMDExplorerRecentRootsDefaultsKey;
extern NSString * const OMDExplorerMarkdownOnlyDefaultsKey;
extern NSString * const OMDExplorerSidebarVisibleDefaultsKey;
extern NSString * const OMDOutlineVisibleDefaultsKey;

// How the editor and preview follow each other in Split mode.
typedef NS_ENUM(NSInteger, OMDSplitSyncMode) {
    OMDSplitSyncModeUnlinked = 0,
    OMDSplitSyncModeLinkedScrolling = 1,
    OMDSplitSyncModeCaretSelectionFollow = 2
};

// Range and default of the scroll speed setting.
static const CGFloat OMDScrollSpeedMinimum = 10.0;
static const CGFloat OMDScrollSpeedMaximum = 40.0;
static const CGFloat OMDScrollSpeedDefault = 20.0;

// Stored setting values, with anything unknown mapped to the default.
OMMarkdownDiagramRenderingPolicy OMDDiagramRenderingPolicyFromInteger(NSInteger value);
OMMarkdownMathRenderingPolicy OMDMathRenderingPolicyFromInteger(NSInteger value);
OMDSplitSyncMode OMDSplitSyncModeFromInteger(NSInteger value);

// Removes settings of features that no longer exist.
void OMDRemoveRetiredDefaults(void);

// GNUstep's own defaults the app wants when nobody has chosen otherwise:
// the theme (preferredTheme, if any), the Windows 95 menu style, the
// window decoration, the backend's offset checks and no app icon.
NSDictionary *OMDGNUstepFallbackDefaults(NSString *preferredTheme);

// Registers OMDGNUstepFallbackDefaults() in the registration domain, so a
// value in the user's or GNUstep's global defaults (a theme chosen in
// Preferences or in GNUstep's own preferences) wins, and nothing is
// written: the global domain is shared with every GNUstep app (#335).
// Call it before NSApplication starts, which reads the theme and the menu
// style.
void OMDRegisterGNUstepFallbackDefaults(NSUserDefaults *defaults, NSString *preferredTheme);
