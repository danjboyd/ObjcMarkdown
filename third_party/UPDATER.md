# The updater (GPUpdaterCore, GPUpdaterUI, gp-update-helper)

`GPUpdaterCore/`, `GPUpdaterUI/` and `gp-update-helper/` are copies of
`updater/objc/` in [danjboyd/gnustep-packager](https://github.com/danjboyd/gnustep-packager),
the Linux and Windows updater (macOS uses Sparkle).

- Source: gnustep-packager `updater/objc` at `v0.1.22` (`2c8e61e`), taken
  whole. Every fix this copy carried on top of `v0.1.4` (#9, #20, #21, #35,
  #36, #37, #49, #50, #69 and the bezel-less progress label) is in that
  release, along with the update checks since `v0.1.9` (each feed asset's
  `versionSignature`, the platform match, a version that must be newer) and
  the `v0.1.21` updater fixes, and from `v0.1.22` Windows hashing of a
  download under a profile path with non-ASCII letters and removal of a
  finished update's download at the next launch. `GPUpdaterDownloadToFile()` now fails when its
  destination exists. The packaging workflows pin the packager at `v0.1.22`
  too. The AppImage and the MSI ship this copy: the app's build (and so
  each package's) makes the libraries and `gp-update-helper` from these
  files, so a fix reaches users only when it's copied here.
- Copied: `Headers/` and `Source/` of each, unchanged. The helper's
  `Source/monocypher/` is Monocypher 4.0.2 (CC0), which checks the update
  payloads' Ed25519 signatures; its README there gives the tarball's hash.
- Ours: the `GNUmakefile`s, which build them with gnustep-make as part of this
  tree (the packager's own `Makefile`s are not copied). The helper builds
  `GPUpdaterCore/Source/GPUpdater.m`, `GPUpdaterDownload.m` and
  `GPUpdaterWinHTTP.c` itself,
  and both link `-lwinhttp` on Windows.
- Signing: `packaging/ci/sign-update-feed.py` adds each payload's
  `edSignature` and `versionSignature` to the feed in the release jobs
  (`--self-test` checks both against the packager's test vector), with the key Sparkle signs the
  macOS updates with (`SPARKLE_ED_PRIVATE_KEY`); the public key is
  `SUPublicEDKey` in `macos/Info.plist`.

Change the updater in gnustep-packager first, then copy the files here and
update the source commit above.
