# Packaging

Phase 8 externalizes backend packaging through `gnustep-packager`.

This repo now owns only:

- build commands
- normalized stage scripts
- downstream manifests
- update-feed metadata and publication policy
- Linux runner preflight
- libvirt-first `OracleTestVMs` clean-machine validation hooks
- OracleTestVMs validation handoff scripts

Current manifests:

- `packaging/manifests/linux-appimage.manifest.json`
- `packaging/manifests/windows-msi.manifest.json`

Pinned external packaging inputs:

- `packaging/inputs.json`

Those inputs are intentionally tracked as external packaging workspace
dependencies rather than git submodules. The main app repo should stay light for
normal development, while release packaging can materialize the exact theme
repos it needs at pinned commits in a sibling workspace.

The Linux Adwaita theme (`linux-adwaita-theme`, from
`danjboyd/plugins-themes-Adwaita`) is fetched and built at its pinned `ref` by
`packaging/scripts/stage-linux-runtime.sh` into `dist/packaging/inputs/`; the
package records it in `metadata/docs/BundledThemes.txt` and the Linux release
workflow appends it to the release notes. To package another theme build on
purpose, pass a source tree (`OMD_ADWAITA_THEME_SOURCE`) or a built bundle
(`OMD_ADWAITA_THEME_BUNDLE_SOURCE`); the recorded provenance then says so.

## Update Policy

`Phase 9A` enables shared update metadata in both manifests through
`gnustep-packager`:

- AppImage uses GitHub Releases for the actual `.AppImage` and `.zsync`
  artifacts plus a stable GitHub Pages feed URL at
  `https://danjboyd.github.io/ObjcMarkdown/updates/linux/stable.json`.
- Windows MSI uses GitHub Releases for the signed `.msi` artifact plus a stable
  GitHub Pages feed URL at
  `https://danjboyd.github.io/ObjcMarkdown/updates/windows/stable.json`.
- Windows packaging continues to use the MSYS2 `clang64` toolchain and the
  stable `UpgradeCode` already recorded in the manifest.
- AppImage updates rely on native AppImage update metadata and the generated
  `.zsync` sidecar rather than repo-local update logic.
- MSI upgrades rely on the existing `UpgradeCode`, numeric MSI version
  normalization inside `gnustep-packager`, and a new signed installer published
  for each release.
- Tagged package workflows publish generated feed JSON to the `gh-pages` branch
  after release assets are uploaded:
  - Linux: `updates/linux/stable.json`
  - Windows: `updates/windows/stable.json`

For the full policy and release invariants, see
`docs/auto-update-policy.md`.

## Local Linux AppImage

On the supported GNUstep/Linux host:

```bash
scripts/ci/run-linux-ci.sh
pwsh ../gnustep/gnustep-packager/scripts/run-packaging-pipeline.ps1 \
  -Manifest packaging/manifests/linux-appimage.manifest.json \
  -Backend appimage \
  -RunSmoke
./scripts/linux/validate-appimage.sh dist/packaging/linux/packages/ObjcMarkdown-0.1.1-rc2-linux-x86_64.AppImage
```

If you want a version override, pass `-PackageVersion 0.1.1-rc2` to the
packager pipeline.

When updates are enabled, the Linux package output should also include:

- `.AppImage.zsync`
- `.update-feed.json`

Linux packaging input expectations:

- `plugins-themes-adwaita` should be present in the sibling packaging workspace
  at the pinned commit chosen for the release.

## Local Windows MSI

From Windows PowerShell with MSYS2 `clang64` installed:

```powershell
pwsh ..\gnustep-packager\scripts\run-packaging-pipeline.ps1 `
  -Manifest packaging\manifests\windows-msi.manifest.json `
  -Backend msi `
  -SkipBackendValidation
```

> **On a machine people use, pass `-SkipBackendValidation`.** Without it the
> pipeline installs the MSI in the account that builds it, starts the app and
> uninstalls it again, which can touch that account's real settings or remove
> a copy already installed there. Leave validation to CI or a disposable VM.

For the tracked clean-machine validation loop, use the OracleTestVMs helper:

```bash
./scripts/windows/otvm-msi-validation.sh create \
  --msi dist/packaging/windows/packages/ObjcMarkdown-0.1.1-rc2-win64.msi \
  --portable-zip dist/packaging/windows/packages/ObjcMarkdown-0.1.1-rc2-win64-portable.zip
```

When updates are enabled, the Windows package output should also include:

- `.update-feed.json`

Windows packaging input expectations:

- app-specific Windows host packages are declared in
  `packaging/manifests/windows-msi.manifest.json` under
  `hostDependencies.windows.msys2Packages`
- the staged/installable runtime must include `WinUITheme`
- the packaged Windows default theme must be `WinUITheme`
- GNUstep is gnustep-cli-new's patched Windows toolchain
  (`toolchain-variant: patched` in `.github/workflows/windows-packaging.yml`,
  pinned with its digests; `windows-build.yml` uses the same release). Its
  patch layer carries `danjboyd/libs-back`'s carry series, which WinUITheme's
  title-bar tabs, shadows and per-monitor DPI need, and the fixes in
  `packaging/patches` the MSI used to build itself. Don't list a package in
  `msys2-package-urls` that replaces one of the layer's files: the packager
  refuses it

- `plugins-themes-winuitheme`

Those should be fetched into the packaging workspace at pinned commits rather
than added as submodules of this repo. If a Windows build VM cannot compile
those theme repos cleanly, treat that as an environment/toolchain issue first,
not as a reason to convert the app repo to submodules.

### Fresh-Binary MSI Rebuild

Do not renew binaries by editing an existing MSI or by reusing a hand-edited
stage tree. Treat every MSI as disposable output generated from a freshly built
and provisioned staged payload.

For a release candidate, run the full `gnustep-packager` pipeline from a clean
Windows build environment:

```powershell
.\gnustep-packager\scripts\run-packaging-pipeline.ps1 `
  -Manifest .\packaging\manifests\windows-msi.manifest.json `
  -Backend msi `
  -PackageVersion 0.1.1-rcNN `
  -InstallHostDependencies `
  -RunSmoke
```

Run this full form only on a clean, disposable Windows machine: it installs,
starts and uninstalls the MSI in the account that runs it.

The full wrapper is required because it runs:

- host dependency preflight
- app build
- app/runtime stage
- theme input provisioning
- shared staged-layout validation
- MSI packaging
- MSI backend validation

Do not set `GP_SKIP_THEME_PROVISION=1` for release candidates. `package
-Backend msi` invokes theme provisioning, but it does not rebuild or restage the
application. Use the full wrapper unless deliberately debugging one phase.

Before invoking the pipeline for a release candidate, remove stale generated
outputs on the Windows build VM:

```powershell
Remove-Item -Recurse -Force .\dist\packaging\windows\stage,
  .\dist\packaging\windows\tmp,
  .\dist\packaging\windows\packages,
  .\dist\packaging\windows\logs -ErrorAction SilentlyContinue
```

The rebuilt MSI is considered to have fresh binaries only when all of these
checks pass:

- the build log is from the same run as the package artifacts
- `metadata\gnustep-packager-theme-report.json` exists in the staged payload
  and records `WinUITheme` at the manifest-pinned commit
- the report's staged `WinUITheme.theme` contains `WinUITheme.dll`, not only
  copied resources
- the MSI diagnostics report has no unresolved runtime dependencies
- backend validation installs, launches, and uninstalls the MSI successfully
- a clean Windows VM confirms the running app loaded
  `runtime\lib\GNUstep\Themes\WinUITheme.theme\WinUITheme.dll`

The important distinction is provenance: copying a valid
`WinUITheme.theme\WinUITheme.dll` from a user GNUstep theme directory proves only
that a theme DLL exists. It does not prove that the DLL was rebuilt from the
pinned source commit. The packager `provision -Backend msi` step and theme
payload report are the evidence for that.

## OracleTestVMs Linux Validation

For the Phase 9C Linux handoff path, use:

```bash
./scripts/linux/otvm-appimage-validation.sh create
```

That script:

- creates a fresh `debian-13-gnome-wayland` lease through `OracleTestVMs`
- expects `OracleTestVMs` to be configured for libvirt-backed Debian leases going forward
- uploads the latest built AppImage
- uploads a small validation document set
- writes a handoff file under `dist/otvm/linux/<lease-id>/handoff.txt`

Destroy a finished lease with:

```bash
./scripts/linux/otvm-appimage-validation.sh destroy <lease-id>
```

## OracleTestVMs Windows Validation

For the Phase 9D and 9E Windows handoff path, use:

```bash
./scripts/windows/otvm-msi-validation.sh create \
  --msi dist/github-run-23612901170/objcmarkdown-windows-0.1.1/ObjcMarkdown-0.1.1.0-win64.msi \
  --portable-zip dist/github-run-23612901170/objcmarkdown-windows-0.1.1/ObjcMarkdown-0.1.1-win64-portable.zip
```

That script:

- creates a separate Windows build lease and Windows clean-test lease through `OracleTestVMs`
- expects `OracleTestVMs` to be configured for libvirt-backed Windows leases going forward
- uploads a source snapshot and build instructions to the build VM
- uploads the MSI, optional portable ZIP, validator, and sample Markdown fixtures to the clean-test VM
- runs unattended MSI install/smoke/uninstall once on the clean-test VM
- writes lease JSON plus a combined handoff file under `dist/otvm/windows/`

Destroy finished Windows leases with:

```bash
./scripts/windows/otvm-msi-validation.sh destroy \
  --build-lease-id <build-lease-id> \
  --test-lease-id <test-lease-id>
```
