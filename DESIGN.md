# ObjcMarkdown design

Last updated: 2026-12-30. Owner: objcmarkdown-lead. Read this before you plan a change to the library (see "Changing shared code").

## What it is for

ObjcMarkdown turns CommonMark and GitHub-flavored Markdown into an `NSAttributedString` that any `NSTextView` can show, on GNUstep (Linux, Windows) and on macOS (Cocoa). Its uses:
- MarkdownViewer, in this repo;
- other apps that render Markdown, such as AIManager's chat, which pins a commit or tag of this repo.

The library renders: tables, math, Mermaid diagrams, highlighted code, task lists, footnotes and a safe subset of HTML. It also offers:
- the structure an app needs to link source and preview: block anchors, source lines, headings and task items;
- the reverse direction: Markdown for a rendered range (`OMMarkdownForAttributedStringRange`).

## Rules it won't break

1. **One parser.** Everything parses through `OMGFMParseDocument()`, from the vendored cmark-gfm, so the renderer, split sync and source highlighter agree on block structure. Never link a system `libcmark` beside it.
2. **The theme decides the look.** Colours, fonts and spacing come from `OMTheme`, which is TOML-configurable; there's a GitHub-like default. Code in the library never names an app, a GNUstep theme or a platform look. An app that wants a different look supplies a theme rather than patching the renderer.
3. **Plain Markdown just works.** A document with no extensions, front matter or settings renders correctly with the default theme. New behaviour is opt-in, through `OMMarkdownParsingOptions` or the theme, and never changes how existing documents render by default.
4. **Safe by default.** Raw HTML is limited to a safe subset. Remote images load only when the app allows it. Nothing in a document runs code, and math and diagram helpers run only known tools, from known directories.
5. **Both platforms, one source.** GNUstep-only code sits under `#if defined(GNUSTEP)`, macOS-only code under `#if !defined(GNUSTEP)`. A change has to build and pass tests on both. On macOS, never write to `NSGlobalDomain`.
6. **A small public API.** Public names start with `OM` and are exported with `OM_EXPORT`. Helpers shared inside the renderer live in `OMMarkdownRendererInternal.h`, which isn't installed and has hidden visibility; everything else stays `static`. Removing or changing a public name is a breaking change and needs a note to the apps that use it.
7. **ASCII source, small readable units.**

## What belongs somewhere else

- **App behaviour**, such as windows, tabs, the explorer, preferences, editing commands and the updater, belongs in `ObjcMarkdownViewer/` or the app that uses the library, not here.
- **How controls look** belongs to the GNUstep theme (Adwaita, WinUITheme, ...) or to Cocoa. That covers buttons, toolbars, menus, header bars and dark mode for chrome. The library styles document content only.
- **GNUstep bugs** are fixed upstream under `docs/UPSTREAM_POLICY.md`. The Linux packages carry the fixes meanwhile in `packaging/patches/`; don't work around them in the library.
- **Packaging and updates** belong to gnustep-packager. Its updater copy lives in `third_party/GP*`, synced whole from a packager release; don't edit it here.

## Quick tests

A build must pass these before it goes to Daniel. The full suites (below) run alongside and don't block.

- **macOS, about 1 minute:** `make -C macos ARCHS=arm64 OMD_WERROR=1 test`. It builds the library, the app and the XCTest bundle with warnings as errors, then runs the tests.
- **Linux (GNUstep), when the change touches GNUstep-only code:** build with `gmake`, then run `xctest ObjcMarkdownTests/ObjcMarkdownTests.bundle`, as in AGENTS.md.
- **What changed:** for rendering, add or update a test in `ObjcMarkdownTests/` that fails without the change. For UI, check it by eye under Adwaita and GNUstep's default theme with the private display scripts in `tools/dev/`.

The full suites are CI on every PR:
- `linux-gnustep-clang`;
- `windows-build`;
- `macos`;
- for packaging changes, the `linux-appimage` and `windows-packaging` dispatch builds.

Release checks run on the installed packages, as AGENTS.md describes.
