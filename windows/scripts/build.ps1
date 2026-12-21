# Builds ADBeam for Windows: the Swift bridge (root package), the C# WinUI 3 app (windows\App\ADBeam.csproj),
# and the bridge plus the Swift runtime DLLs it needs, which go next to ADBeam.exe.
#   powershell -ExecutionPolicy Bypass -File windows\scripts\build.ps1 [-SwiftConfig debug|release]
#     Output: windows\App\bin\publish\ (a folder with the .NET and Swift runtimes; the Windows App Runtime 2 must be
#     installed).
#   powershell -ExecutionPolicy Bypass -File windows\scripts\build.ps1 -Portable
#     Output: windows\dist\ADBeam-<version>-win-<arch>.zip, an ADBeam\ folder: the app compiled with Native AOT, the
#     release bridge and the Swift and VC++ runtimes. The version is the app's, from scripts/build-app.sh.
# Builds for the machine it runs on: win-arm64 or win-x64 (no cross-compiling). GitHub Actions builds x64
# (.github/workflows/x64-builds.yml).
param(
    [ValidateSet("debug", "release")][string]$SwiftConfig = "debug",
    [switch]$Portable
)
$ErrorActionPreference = "Stop"

$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$app = Join-Path $root "windows\App"
$msvcArch, $swiftArch = switch ($env:PROCESSOR_ARCHITECTURE) {
    "ARM64" { "arm64", "aarch64" }
    "AMD64" { "x64", "x86_64" }
    default { throw "unsupported machine: $_" }
}
$rid = "win-$msvcArch"
if ($Portable) { $SwiftConfig = "release" } # no swiftSwiftOnoneSupport, smaller and faster
$out = if ($Portable) { Join-Path $app "bin\portable\publish" } else { Join-Path $app "bin\publish" }
$native = Join-Path $app "bin\native\$rid" # ADBeamNativeDir's default in ADBeam.csproj
$dist = Join-Path $root "windows\dist"
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { $env:Path = "$env:ProgramFiles\dotnet;$env:Path" }

$version = $null
if ($Portable) {
    if ((Get-Content (Join-Path $root "scripts\build-app.sh") -Raw) -match '(?m)^VERSION="([^"]+)"') { $version = $Matches[1] }
    else { throw "no VERSION=""..."" line in scripts\build-app.sh" }
}

# 1. Swift bridge.
Push-Location $root
try {
    swift build --product WirelessADBBridge -c $SwiftConfig
    if ($LASTEXITCODE -ne 0) { throw "swift build failed" }
} finally { Pop-Location }
$cfgDir = if ($SwiftConfig -eq "release") { "Release" } else { "Debug" }
$products = Join-Path $root ".build\out\Products\$cfgDir-windows-$swiftArch"
$bridge = Join-Path $products "WirelessADBBridge.dll"
if (-not (Test-Path $bridge)) { throw "not found: $bridge" }

# 2. Stage the bridge and the closure of the DLLs it imports (found with dumpbin /dependents) in bin\native\<rid>\.
#    ADBeam.csproj takes them from there as content: next to ADBeam.exe.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -property installationPath
$dumpbin = Get-ChildItem "$vs\VC\Tools\MSVC" -Recurse -Filter dumpbin.exe |
    Where-Object { $_.FullName -match "Host$msvcArch\\$msvcArch\\" } | Select-Object -First 1 -ExpandProperty FullName
$swiftCore = (& where.exe swiftCore.dll | Select-Object -First 1)
if (-not $swiftCore) { throw "swiftCore.dll not on PATH (Swift runtime)" }
$runtime = Split-Path $swiftCore
# The VC++ runtime is app-local too, so the app runs without the redistributable installed: from Visual Studio's
# redist folder, else System32.
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\$msvcArch\Microsoft.VC*.CRT" -Directory -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
$sources = @($products, $runtime) + @($crt | Where-Object { $_ })

if (Test-Path $native) { Remove-Item $native -Recurse -Force }
New-Item -ItemType Directory $native | Out-Null
$copied = @{}
$queue = New-Object System.Collections.Queue
$queue.Enqueue($bridge)
while ($queue.Count -gt 0) {
    $dll = $queue.Dequeue()
    $name = Split-Path $dll -Leaf
    if ($copied.ContainsKey($name)) { continue }
    Copy-Item $dll $native -Force
    $copied[$name] = $dll
    foreach ($line in (& $dumpbin /nologo /dependents $dll)) {
        if ($line -notmatch "^\s+(\S+\.dll)\s*$") { continue }
        $dep = $Matches[1]
        if ($copied.ContainsKey($dep)) { continue }
        $found = $sources | ForEach-Object { Join-Path $_ $dep } | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $found -and $dep -match "^(vcruntime140(_1)?|msvcp140(_\w+)?)\.dll$") { $found = Join-Path $env:SystemRoot "System32\$dep" }
        if ($found) { $queue.Enqueue($found) }
    }
}
"Swift DLLs staged: " + (($copied.Keys | Sort-Object) -join ", ")

# 3. C# app (a copy still running from the output would lock its files). A fresh output folder, so nothing stale
#    (such as DLLs from an earlier Windows App SDK package set) is left in it.
Get-Process ADBeam* -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -like "$out\*" -or $_.Path -like "$dist\*" } | Stop-Process -Force
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
$publish = @((Join-Path $app "ADBeam.csproj"), "-c", "Release", "-r", $rid, "-o", $out, "--nologo", "-v", "quiet")
if ($Portable) {
    # Native AOT links with MSVC. Its own lookup needs vcvarsall's VC environment, which a Build Tools install
    # without the C++ workload lacks, so hand it link.exe and the libraries found here.
    $msvcBin = Split-Path $dumpbin
    $msvcRoot = (Resolve-Path "$msvcBin\..\..\..").Path
    $kits = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots").KitsRoot10
    $sdkLib = Get-ChildItem "$kits\Lib" -Directory | Where-Object { Test-Path "$($_.FullName)\um\$msvcArch\kernel32.lib" } |
        Sort-Object { [version]$_.Name } | Select-Object -Last 1 -ExpandProperty FullName
    if (-not $sdkLib) { throw "no Windows SDK libraries for $msvcArch in $kits" }
    $env:Path = "$msvcBin;$env:Path"
    $env:LIB = "$msvcRoot\lib\$msvcArch;$sdkLib\ucrt\$msvcArch;$sdkLib\um\$msvcArch"
    $publish += "-p:ADBeamPortable=true", "-p:Version=$version", "-p:IlcUseEnvironmentalTools=true"
}
dotnet publish @publish
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

if (-not $Portable) {
    $size = (Get-ChildItem $out -Recurse -File | Measure-Object Length -Sum).Sum
    "{0}: {1:N1} MB" -f $out, ($size / 1MB)
    return
}

# 4. Portable: zip the folder as ADBeam\, without the debug symbols.
$stage = Join-Path $app "bin\portable\zip"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
$folder = Join-Path $stage "ADBeam"
New-Item -ItemType Directory $stage | Out-Null
Copy-Item $out $folder -Recurse
Get-ChildItem $folder -Recurse -Filter *.pdb | Remove-Item
New-Item -ItemType Directory $dist -Force | Out-Null
$zip = Join-Path $dist "ADBeam-$version-$rid.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path $folder -DestinationPath $zip -CompressionLevel Optimal
$unpacked = (Get-ChildItem $folder -Recurse -File | Measure-Object Length -Sum).Sum
"{0}: {1:N1} MB ({2:N1} MB unpacked)" -f $zip, ((Get-Item $zip).Length / 1MB), ($unpacked / 1MB)
