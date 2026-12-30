# Build an unsigned x64 MSIX for Microsoft Partner Center, never for sideloading.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$IdentityName,
    [Parameter(Mandatory)][string]$Publisher,
    [Parameter(Mandatory)][string]$PublisherDisplayName,
    [Parameter(Mandatory)][string]$Version
)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$sdk = Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\bin"
$makeAppx = Get-ChildItem "$sdk\10.*\x64\makeappx.exe" -File -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
    Select-Object -First 1
if (-not $makeAppx) { throw "Install the Windows 10/11 SDK with x64 MakeAppx." }
if ((python -c "import sysconfig; print(sysconfig.get_platform())") -ne "win-amd64") {
    throw "Build on x64 Windows with x64 Python."
}

# Always rebuild and smoke-test the current sources, not an old preview ZIP.
& .\build_windows.ps1
& .\.build-env\Scripts\python.exe store_package.py --makeappx $makeAppx.FullName `
    --name $IdentityName --publisher $Publisher --display $PublisherDisplayName --version $Version
if ($LASTEXITCODE -ne 0) { throw "Microsoft Store packaging failed." }
