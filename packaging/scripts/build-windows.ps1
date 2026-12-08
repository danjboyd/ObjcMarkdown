[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# cmark-gfm is vendored and compiled into libObjcMarkdown, so no MSYS2 cmark
# package needs syncing into the GNUstep toolchain.

& .\packaging\scripts\ensure-windows-theme-inputs.ps1 | Out-Null
if ($LASTEXITCODE -ne 0) {
  throw "ObjcMarkdown Windows theme preparation failed."
}

# The GNUstep fixes the MSI needs (#94, #121, WinUITheme's backend) come
# with gnustep-cli-new's patched toolchain (windows-packaging.yml,
# toolchain-variant: patched), so nothing is rebuilt here (#339).

& .\scripts\windows\build-from-powershell.ps1 -Task command -Command "make OMD_SKIP_TESTS=1"
if ($LASTEXITCODE -ne 0) {
  throw "ObjcMarkdown Windows build failed."
}
