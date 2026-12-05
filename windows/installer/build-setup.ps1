param(
    [ValidateRange(0, 65535)]
    [int] $BuildNumber = 0,
    [string] $Compiler = ''
)

$ErrorActionPreference = 'Stop'
$projectPath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$pubspecText = Get-Content -Raw -LiteralPath (Join-Path $projectPath 'pubspec.yaml')
$versionMatch = [regex]::Match($pubspecText, '(?m)^version: *(\d+\.\d+\.\d+)\+(\d+)\s*$')
if (!$versionMatch.Success) { throw 'pubspec.yaml must contain a version like 1.1.0+19.' }
$appVersion = $versionMatch.Groups[1].Value
if ($BuildNumber -eq 0) { $BuildNumber = [int] $versionMatch.Groups[2].Value }
if ($BuildNumber -lt 1 -or $BuildNumber -gt 65535) { throw 'Invalid Windows build number.' }
$fullVersion = "$appVersion+$BuildNumber"
if (!$Compiler) {
    $compilerCommand = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    $Compiler = if ($compilerCommand) { $compilerCommand.Source } else {
        Join-Path $env:ProgramFiles 'Inno Setup 7\ISCC.exe'
    }
}
if (!(Test-Path -LiteralPath $Compiler -PathType Leaf)) { throw 'Inno Setup compiler not found.' }

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$visualStudio = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Redist.14.Latest -property installationPath
if (!$visualStudio) { throw 'Visual C++ redistributable files were not found.' }
$runtime = Get-ChildItem -Path (Join-Path $visualStudio 'VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT') -Directory |
    Sort-Object { [version] $_.Parent.Parent.Name } -Descending | Select-Object -First 1
if (!$runtime) { throw 'The Visual C++ x64 runtime was not found.' }

Push-Location -LiteralPath $projectPath
try {
    flutter build windows --release --build-name=$appVersion --build-number=$BuildNumber "--dart-define=FORAGE_WINDOWS_VERSION=$fullVersion"
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed.' }

    $bundlePath = 'build/windows/x64/runner/Release'
    $app = Get-Item -LiteralPath "$bundlePath/forage.exe"
    if ($app.VersionInfo.ProductVersion -ne $fullVersion) {
        throw "Unexpected Windows executable version: $($app.VersionInfo.ProductVersion)"
    }
    foreach ($requiredFile in @('flutter_windows.dll', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin')) {
        if (!(Test-Path -LiteralPath "$bundlePath/$requiredFile" -PathType Leaf)) {
            throw "Incomplete Windows bundle: $requiredFile"
        }
    }
    Copy-Item -Path (Join-Path $runtime.FullName '*.dll') -Destination $bundlePath -Force

    & $Compiler '/Qp' "/DMyAppVersion=$fullVersion" "/DMyFileVersion=$appVersion.$BuildNumber" (Join-Path $PSScriptRoot 'forage.iss')
    if ($LASTEXITCODE -ne 0) { throw 'Windows installer build failed.' }
    if (!(Test-Path -LiteralPath 'build/installer/Forage-Zouhour-Setup.exe' -PathType Leaf)) {
        throw 'Windows installer is missing.'
    }
    if ($env:GITHUB_OUTPUT) {
        "version=$fullVersion" | Out-File -FilePath $env:GITHUB_OUTPUT -Encoding utf8 -Append
    }
} finally {
    Pop-Location
}
