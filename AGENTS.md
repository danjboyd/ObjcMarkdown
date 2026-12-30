## Project
Objective-C library (GNUstep + macOS compatible) that converts CommonMark Markdown
to `NSAttributedString`, plus a minimal viewer app.

## Goals
- Target CommonMark first, then add GitHub-flavored extensions.
- Provide a default GitHub-like theme with TOML configuration.
- Keep the MVP API simple; leave hooks for customization later.

## Build (GNUstep / Linux)
Prereqs:
- GNUstep installed and available at `/usr/GNUstep`.
- `gmake` and a C/ObjC toolchain.

Steps:
1) `source /usr/GNUstep/System/Library/Makefiles/GNUstep.sh`
2) `gmake`
3) Run app: `gmake run` or `gmake run AGENTS.md` to open a file directly

Notes:
- GNUstep Base version on this box (from `GSConfig.h`): 1.31.1.

## Tests (GNUstep / Linux)
Framework:
- `tools-xctest` (installed). Source checkout at `../gnustep/tools-xctest`.

Workflow:
1) Source GNUstep environment: `source /usr/GNUstep/System/Library/Makefiles/GNUstep.sh`
2) Build: `gmake`
3) Ensure lock dir exists: `mkdir -p ~/GNUstep/Defaults/.lck`
4) Run tests: `LD_LIBRARY_PATH=$PWD/ObjcMarkdown/obj:/usr/GNUstep/System/Library/Libraries xctest ObjcMarkdownTests/ObjcMarkdownTests.bundle`

## Process
- Never read, copy, print, or use `~/.aimgr/client.json`, AIManager client tokens, or keyring/Secret Service secrets, even for checks. Use only your own MCP tools and AIManager asks. The separately authorized `aimanager-lead` iep-dale credential exception does not apply to this project.
- Route every decision, approval, hands-on action, or review needed from Dan through AIManager: use `ask.create`, or `lead.forward_ask` for an agent's ask. Check the returned ask ID, status, and target before saying it reached Dan. Chat, mailbox, handoff text, and status alone do not file the question. Reuse an existing ask for the same pending decision; if an answered ask no longer covers the current question, file the new question with a cross-reference. Diagnose a lost answer with AIManager rather than asking Dan to decide it again.
- Make actionable AIManager asks clickable: use `approve` or `choice` with clear options and, when another agent needs the answer, the exact target and `deliver_text`. Labels must distinguish approval, message-only, and hold actions. Use `hands_on` or `freeform` only when Dan must physically do something or provide prose. Verify the returned options and rendering path. Repair a pending prose-only decision ask through `ask.update`; if its kind cannot change, withdraw it and cross-link one structured replacement. Never duplicate an already answered decision to repair delivery.
- In every AIManager ask, "you" means Dan and "I" means the agent filing it. Name every other agent and say who performs each step; use "You run" only for Dan's action (with a `dan` command block) and "I'll run ... after your yes" for the filing agent's action.
- When showing Dan a mockup or artifact page, also send its HTML with `laptop.open` under his standing request. For an AIManager ask link to a claude.ai page, set the link `account` to the publishing account.
- Read `DESIGN.md` (what the library is for, the rules it won't break, what belongs elsewhere, the quick tests) before planning a change to the library.
- Before asking the user to run the app, the agent should build and get tests green.
- To check the app by eye without touching the desktop, use the private GNOME display scripts in `tools/dev/` (see `tools/dev/README.md`). The latest session handoff is `docs/internal/handoff-2026-11-12.md` (0.2.8 released; maintenance mode).
- Track bugs and work as GitHub issues in `danjboyd/ObjcMarkdown`. `OpenIssues.md` and `ClosedIssues.md` are the archive of the earlier file-based tracker; don't add to them.
- Anything sent to a project we don't own (GNUstep above all: patches, issues, comments) follows `docs/UPSTREAM_POLICY.md`: prepared with tests or a reproducer and the GCC check, reviewed and signed off by Dan in `docs/UPSTREAM_SIGNOFF.md` for that exact hash, sent only when he asks. GNUstep fixes the Linux packages carry meanwhile are in `packaging/patches/`.
- Before any `upstream.propose`, follow the target project's CONTRIBUTING, code of conduct, AI-assistance and disclosure rules, CLA, templates, required tests, and submission channel. Start the proposal with an "Upstream policy" line linking the documents checked and explaining compliance; revise any pending proposal missing that line before Dan reviews it.
- Use git commit author `Daniel Boyd <danieljboyd@icloud.com>` for all commits in this repo.
- Use the GitHub account `danjboyd` for commits, pushes, PRs, releases, and other GitHub-authenticated operations for this repo.
- If `gh auth status` shows a different active account, switch with `gh auth switch -u danjboyd` before doing GitHub-authenticated work.
- Going forward, use `OracleTestVMs` configured for libvirt-backed leases as the default VM path for Debian and Windows UAT/validation unless the user explicitly asks for a different backend.
- Release checks (UAT, theme audits, by-eye passes for a release) run on the installed package from CI: the MSI, the AppImage or Flatpak, the dmg. Not a dev build or a locally installed theme. Record the theme commit the package bundles (Linux and Windows) in the check's report; the 0.2.0 MSI shipped a WinUITheme months older than the one its audits ran against.
- Release candidates are tags with a `-` (`v0.2.1-rc1`): marked pre-release and kept out of the stable update feeds. ObjcMarkdown is a shared project (AIManager ask #14893). Once all checks pass, its owner (objcmarkdown-lead) merges, tags release candidates and publishes pre-releases, then sends Daniel a one-line note. A final release (one that reaches the App Library or that installed copies update to) needs Daniel's yes as an AIManager ask, and so does any release with a failed check or a security-sensitive change.
- Windows MSI release requirements:
  - bundle `WinUITheme` with the installed runtime payload
  - set `WinUITheme` as the default packaged Windows theme unless the user explicitly changes it

## UI design principle
The app is the app; the theme and the user's theme settings decide whether it looks like GNOME, GNUstep, Windows or anything else. Follow this in every UI change:
1. Standard controls only: NSButton, NSSegmentedControl, NSPopUpButton, NSColorWell, NSSlider, NSSwitch, NSTextField, plain NSToolbarItems with images, so each theme draws them. No custom views that paint chrome (backgrounds, borders, pills, cards, rounded plates, "active" states). A custom `drawRect:` is fine for the document itself (the rendered preview, a diagram, an image), not for chrome.
2. System colours only for chrome: `windowBackgroundColor`, `controlBackgroundColor`, `textBackgroundColor`, `controlShadowColor` (lines, borders), `labelColor`/`secondaryLabelColor`/`controlTextColor`, `selectedControlColor`/`keyboardFocusIndicatorColor`, `toolTipColor`/`toolTipTextColor` (transient notices). Never hard-code, blend or pick an accent.
3. No app-level light/dark setting, no light and dark icon sets, no recolouring icons in the app. Light or dark is the theme's and the desktop's choice. Three settings are allowed in Preferences: the GNUstep theme (it writes the global `GSTheme` default, the same one GNUstep's own preferences use, and takes effect on the next launch), the layout density (spacing and sizes only), and where the menus go (a menu bar or a menu button, for this app; #185). They choose which theme draws the app, how roomy it is and how the theme presents its menus; none may make the app paint itself to imitate a theme.
4. One monochrome ("symbolic") icon set, named `<name>-symbolic` (or `...Template`) so themes that tint template images find them; when loading from a file, `-setName:` the image with that name. The app's set is in `Resources/icons`, made by `tools/icons/make-symbolic-icons.py`; load it with `OMDSymbolicImageNamed()`. (The Adwaita theme tints them in buttons, toolbar items, menus and segmented controls.)
5. Declare intent and let the theme present it: `-setTitleWithRepresentedFilename:`, a toolbar with a flexible space between start and end items, Info.plist declarations a theme may read (`GnomeThemeHeaderBarToolbar`). Don't declare what is the user's choice (menu bar vs primary menu: `GnomeThemeMenuStyle`). The AppImage alone seeds `GnomeThemeMenuStyle = primary` as a packaged default, written only when unset (`packaging/manifests/linux-appimage.manifest.json`); Dan's call, and Preferences still changes the menus. The header bar needs no default: the Linux packages carry the theme's libs-gui patch (`packaging/patches/libs-gui/0002-...`), which installs the selected theme's `GSBackHandlesWindowDecorations` before the backend starts.
6. No theme detection: don't branch on a theme's name, and don't add settings that only make sense for one theme (the theme chooser in rule 3 lists whatever themes are installed). One setting may write the documented per-app defaults of several themes for the same choice, without asking which theme is active: the Menus setting writes both `WinUIThemeMenuStyle` and `GnomeThemeMenuStyle`. If something truly can't be expressed otherwise, keep it to one small check of a capability, not a name, and file the gap with the theme or GNUstep.
7. Keep the app usable and native-looking under both GNUstep's default theme and Adwaita, and check UI changes under both.

GNUstep notes for this:
- Images drawn with `-lockFocus` are window-cached reps and may composite blank; `graphicsContextWithBitmapImageRep:` can stay empty. Prefer a standard control, or write pixels directly.
- On Windows a shared image's cached copy can stay blank too (the formatting bar's icons drew nothing under any theme), so `OMDSymbolicImageNamed()` sets `NSImageCacheNever`. A theme's tinted copies need the same care (plugins-themes-winuitheme#64).
- Image-only buttons: don't use rounded/textured bezels, whose padding can squeeze the image to nothing; use plain toolbar items or borderless buttons.
- NSPopover isn't usable in GNUstep 0.32; a custom popover panel may be an unavoidable exception, drawn in system colours.
- Custom views in toolbars must handle `-mouseDown:` themselves (or be real NSControls), or a header bar may take the press for a window drag.
- Instant-apply preferences: no Close/OK buttons (the window's close button closes); confirm destructive actions such as Restore Defaults.
- Tests and UI checks must not touch the user's settings or running apps: GNUstep ignores `$HOME` for defaults, so `tools/dev/` points `GNUSTEP_CONFIG_FILE` at a private copy of `/etc/GNUstep/GNUstep.conf` (mode 600) with its own defaults directory, and only ever stops the MarkdownViewer it started. Never stop the app by name (`pkill -x MarkdownViewer`).

## Build (macOS)
The Mac build uses Apple's clang and Cocoa, not GNUstep. `macos/Makefile` reads the source lists from the GNUstep makefiles, so a file added there is built here too.

Prereqs: Xcode (or its command line tools plus XCTest), and `git submodule update --init` for TextViewVimKit.

Steps:
1) `make -C macos` builds `macos/build/MarkdownViewer.app` (universal; `ARCHS=arm64` for a quicker native build, `OMD_WERROR=1` to treat warnings as errors).
2) `make -C macos test` builds and runs the XCTest bundle with `xcrun xctest`.
3) `make -C macos run` opens the app; `make -C macos dmg` makes the disk image (`OMD_VERSION=0.1.2-rc1` for another version than `VERSION`).

Notes:
- GNUstep-only code is under `#if defined(GNUSTEP)` (gnustep-make defines it); macOS-only code under `#if !defined(GNUSTEP)`. Never write to `NSGlobalDomain` on macOS: it is the system's, shared with every app.
- On macOS the system draws the app: no GNUstep theme setting, SF Symbols for the symbolic icons (template PNGs as the fallback), the system's light/dark appearance followed live.
- From macOS 14 views don't clip to their bounds; clip custom drawing to `-bounds` rather than filling the dirty rect.
- The Quick Look preview (`macos/QuickLook`, built into `Contents/PlugIns/MarkdownPreview.appex`, sandboxed) renders a Markdown file in the Finder with the library and `OMDTextView`. To try a build without installing it: `pluginkit -a macos/build/MarkdownViewer.app/Contents/PlugIns/MarkdownPreview.appex`, then `qlmanage -p file.md`; undo with `pluginkit -r` on the same path.

## Dependencies
- `cmark-gfm` (vendored in `third_party/cmark-gfm`, compiled into the library) for CommonMark + GFM parsing. Parse through `OMGFMParseDocument()` (`ObjcMarkdown/OMGFMParser.h`) so the renderer, split sync and source highlighter agree on block structure; never link a system `libcmark` alongside it.
- `tomlc99` (vendored in `third_party/tomlc99`) for theme TOML parsing.

## Structure (expected)
- `ObjcMarkdown/` library sources
  - The renderer is split by topic: `OMMarkdownRenderer.m` (the class, block and inline rendering, final passes), `OMMarkdownRendererSource.m` (rendered objects, block anchors, source lines), `OMMarkdownRendererCode.m` (syntax highlighting), `OMMarkdownRendererImages.m`, `OMMarkdownRendererMath.m`, `OMMarkdownRendererTables.m`, `OMMarkdownRendererHTML.m` (the safe HTML subset) and `OMMarkdownRendererMermaid.m`. Helpers shared between them are declared in `OMMarkdownRendererInternal.h` (not installed; hidden visibility); everything else stays `static`.
- `ObjcMarkdownViewer/` app sources
- `Resources/` theme TOML and assets

## Conventions
- Keep code ASCII by default.
- Prefer small, readable Objective-C units with minimal magic.
