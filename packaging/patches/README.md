# GNUstep patches the Linux and Windows packages carry

Fixes to GNUstep that the app's Linux and Windows builds apply until they
are fixed upstream:

- the Flatpak (`packaging/flatpak/io.github.danjboyd.MarkdownViewer.yml`,
  as `patch` sources of the gnustep-base, gnustep-gui and gnustep-back
  modules);
- the CI image (`ci/linux/Dockerfile`), which also builds the AppImage;
  `ci-image.yml` passes this directory as the `patches` build context.
  After a change here the image is rebuilt, and both workflows that pin
  its digest (`linux-gnustep-clang.yml`, `linux-appimage.yml`) need the
  new one.
- the Windows MSI: nothing here. The MSI builds on gnustep-cli-new's
  patched Windows toolchain (`toolchain-variant: patched` in
  `windows-packaging.yml`, #339), whose patch layer carries the base hash
  and gui layout fixes (#94), the theme-defaults fix, libs-gui 3f5efad1
  (`NSScrollView` re-tiling without end, #121) and the libs-back series
  WinUITheme needs. When a fix here changes, check that the layer still
  carries the same one.

Each patch applies to the commit the Linux builds pin; check it before
moving the pin. The macOS build uses Cocoa and doesn't need them.

| Patch | Fixes | Upstream |
|---|---|---|
| `libs-base/0001-GSAttributedString-hash-...` | Attribute dictionaries cached by count: building text with many distinct attributes is quadratic (#94) | not sent |
| `libs-gui/0002-GSTheme-let-a-theme-turn-...` | A theme that draws the window decorations (Adwaita's header bar) sets `GSBackHandlesWindowDecorations NO` in its GSThemeDomain, but the backend read it before the theme loaded, so every user had to set it by hand. Installs that one default from the selected theme's Info-gnustep.plist just before the display server is created, unless the user set it. On Windows it installs WinUITheme's `YES`, the win32 backend's default anyway. From the Adwaita theme's `Docs/upstream-patches/libs-gui/` (`bd5a983`), without its ChangeLog entry | prepared in the theme repo (plugins-themes-Adwaita#13), not sent |
| `libs-gui/0001-GSLayoutManager-compile-out-...` | `-_sanityChecks` walks every glyph run on each glyph generation: layout is quadratic (#94) | reported as gnustep/libs-gui#992 (issue); patch not sent |
| `libs-back/0001`-`0005` (`x11-keep-the-window-manager-functions-...`, `x11-type-menus-...`, `x11-an-alpha-channel-...`, `x11-cairo-window-shadows-and-rounded-corners-...`, `x11-cairo-popover-shadows-...`) | What the Adwaita theme needs for libadwaita's windows: Motif hints that keep the window manager's functions, GTK's window types for menus, tool tips and drag images, a 32-bit visual, and the shadow margin with rounded corners (`GSBackWindowShadows`, `GSBackWindowCornerRadius`) and menu popover shadows, all asked for by the theme's GSThemeDomain. Without them the header bar window is a square opaque rectangle. Linux only. The theme's series (`Docs/upstream-patches/libs-back/`, on master `23fbe39`), without its ChangeLog entries; it goes before 0006-0009, which apply on top of it | 0001 sent as gnustep/libs-back#244; the rest prepared in the theme repo, not sent |
| `libs-back/0006-x11-list-WM_DELETE_WINDOW-...` | Windows the theme decorates don't list `WM_DELETE_WINDOW`, so Alt+F4 or a close from the Overview or dock makes Mutter kill the app, unsaved edits and all. Linux only (the MSI uses the win32 backend). Backport to 0.32 of danjboyd/libs-back `x11-wm-delete-window` (1ecd259), as LinDirStat carries it | not sent |
| `libs-back/0007-x11-answer-TARGETS-and-text-uri-list-...` | A file dragged out of the app (the Share dialog, #175) was refused by every drop target: the backend answered neither `TARGETS` nor `text/uri-list`, nor refused other types. Linux only | prepared for upstream (`docs/upstream-patches/libs-back/0001-...`, danjboyd/libs-back-xdnd `5bcfb0b`); carried first, to live with it, before sending |
| `libs-back/0008-x11-speak-XDND-version-3-and-send-...` | Drags announced XDND version 2, which GTK ignores, and the version check was inverted, so no time stamp (and at version 3 no action) was sent. With 0007, files drop on Nautilus. Linux only | prepared for upstream (`docs/upstream-patches/libs-back/0002-...`, `7be8987`); carried first |
| `libs-back/0009-xpbs-offer-copied-files-as-text-uri-list-...` | Files copied in a GNUstep app (Share's Copy, #193) were offered on the clipboard only as `FILE_NAME`, which file managers don't read. Now also `text/uri-list` and `x-special/gnome-copied-files` (Nemo, Caja, Thunar and GTK 3 Files need the latter; GNOME Files 48 already pasted ours from the `text/uri-list` libs-sharing writes). Linux only | prepared for upstream (`docs/upstream-patches/libs-back/0003-...`, branch `ai-policy/clipboard-file-copies` `c5c9fad` in `~/git/gnustep/libs-back-clipfiles`); carried first |

These are our own fixes, carried here. Sending them to GNUstep is separate
and follows [docs/UPSTREAM_POLICY.md](../../docs/UPSTREAM_POLICY.md): they
would need GNUstep regression tests, ChangeLog entries and Dan's sign-off
first.
