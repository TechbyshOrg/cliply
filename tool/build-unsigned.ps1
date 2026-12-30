<#
.SYNOPSIS
Builds the unsigned APK and AAB of one commit, ready to be approved and then signed.

.DESCRIPTION
Builds from a fresh copy of the commit, never from the working folder, so nothing that
isn't committed can get in. It never looks for or uses a signing key, and never publishes,
tags or pushes anything. The result goes beside the repository, in
cliply-releases\<version>\unsigned, with the record to approve in approved-release.json.

.PARAMETER Commit
The full 40-character commit.

.PARAMETER Rehearsal
Builds with this version instead of the one in pubspec.yaml, for example 1.4.0+7, to try
the release build before the version is approved. Needs -OutputDir. The result has no
record to approve, so it can't be signed by mistake.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$Commit,
    [ValidatePattern('^\d+\.\d+\.\d+\+\d+$')][string]$Rehearsal,
    [string]$OutputDir
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$Package = 'com.techbysh.cliply'
$Repo = Split-Path -Parent $PSScriptRoot

# Native programs write notes to stderr, so only the exit code counts.
function Invoke-Step([string]$Name, [scriptblock]$Command) {
    Write-Host "  $Name"
    $ErrorActionPreference = 'Continue'
    & $Command | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Name failed." }
}
function Get-Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

if ($Rehearsal -and -not $OutputDir) { throw 'A rehearsal needs -OutputDir, away from the real releases.' }
$pubspec = (& git -C $Repo show "${Commit}:pubspec.yaml") -join "`n"
if ($LASTEXITCODE -ne 0 -or $pubspec -notmatch '(?m)^version: (\d+\.\d+\.\d+\+\d+)\s*$') { throw 'The commit is missing or has no version.' }
$version, $code = $(if ($Rehearsal) { $Rehearsal } else { $Matches[1] }) -split '\+'
if (-not $OutputDir) {
    $release = Join-Path (Split-Path -Parent $Repo) "cliply-releases\$version"
    if (Test-Path -LiteralPath (Join-Path $release 'signed')) { throw "Version $version is already signed. Raise the version in pubspec.yaml first." }
    $OutputDir = Join-Path $release 'unsigned'
}
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir).TrimEnd('\')
if (Test-Path -LiteralPath $OutputDir) { throw "The output folder already exists: $OutputDir`nNothing is overwritten." }
if ("$OutputDir\".StartsWith("$Repo\", [StringComparison]::OrdinalIgnoreCase)) { throw 'The output folder must be outside the Git repository.' }

$sdk = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk") | Where-Object { $_ -and (Test-Path "$_\build-tools") } | Select-Object -First 1
if (-not $sdk) { throw 'Android build-tools were not found. Set ANDROID_HOME.' }
$tools = Get-ChildItem "$sdk\build-tools" -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } | Select-Object -Last 1

$work = Join-Path ([IO.Path]::GetTempPath()) "cliply-build-$($Commit.Substring(0, 8))"
if (Test-Path -LiteralPath $work) { throw "A copy from an earlier build is in the way: $work" }
$place = Get-Location
$done = $false
try {
    Write-Host "Cliply $version ($code) from $Commit"
    Invoke-Step 'Copying the commit' { git clone --quiet --no-checkout $Repo $work }
    Set-Location -LiteralPath $work
    Invoke-Step 'Checking it out' { git -c advice.detachedHead=false checkout --quiet $Commit }
    if ((git ls-files) -match '(^|/)key\.properties$|\.(jks|keystore|p12|pfx)$') { throw 'The commit contains signing files.' }

    $versionArguments = @("--build-name=$version", "--build-number=$code")
    Invoke-Step 'Getting packages' { flutter pub get --enforce-lockfile }
    # The same commands as the workflows.
    Invoke-Step 'Building the APK' { flutter build apk --release --obfuscate --split-debug-info=build/symbols/apk @versionArguments }
    Invoke-Step 'Building the AAB' { flutter build appbundle --release --obfuscate --split-debug-info=build/symbols/aab @versionArguments }

    $apk = 'build\app\outputs\flutter-apk\app-release.apk'
    $badging = (& "$($tools.FullName)\aapt2.exe" dump badging $apk) -join "`n"
    if (-not $badging.Contains("package: name='$Package' versionCode='$code' versionName='$version'")) { throw 'The APK has the wrong package or version.' }
    if ($badging -match 'application-debuggable|testOnly') { throw 'The APK is a debug or test build.' }
    Invoke-Step 'Checking 16 KB alignment' { & "$($tools.FullName)\zipalign.exe" -c -P 16 4 $apk }
    $java = @($env:JAVA_HOME, "$env:ProgramFiles\Android\Android Studio\jbr") | Where-Object { $_ -and (Test-Path "$_\bin\java.exe") } | Select-Object -First 1
    if (-not $java) { throw 'No Java development kit was found. Set JAVA_HOME.' }
    $ErrorActionPreference = 'Continue'
    & "$java\bin\java.exe" -jar "$($tools.FullName)\lib\apksigner.jar" verify $apk 2>$null | Out-Null
    $signed = $LASTEXITCODE -eq 0
    $ErrorActionPreference = 'Stop'
    if ($signed) { throw 'The APK is signed. It must not be.' }

    $file = "Cliply-$version-$code-UNSIGNED"
    [void](New-Item -ItemType Directory -Force -Path "$OutputDir\debug-symbols")
    Copy-Item $apk "$OutputDir\$file-universal.apk"
    Copy-Item 'build\app\outputs\bundle\release\app-release.aab' "$OutputDir\$file.aab"
    Copy-Item 'build\symbols\apk', 'build\symbols\aab', 'build\app\outputs\mapping\release\mapping.txt' "$OutputDir\debug-symbols" -Recurse

    $utf8 = New-Object Text.UTF8Encoding($false)
    $lines = @("# Cliply $version ($code), unsigned", '', "Source commit: ``$Commit``", '')
    if ($Rehearsal) {
        $lines += 'REHEARSAL. The version was set for this build only. Not approved, not for signing or publishing.'
    } else {
        $lines += 'Not approved yet. To approve it, copy approved-release.json to tool\ in the repository and commit it.'
        $record = [ordered]@{
            commit = $Commit; version = $version; versionCode = $code
            apkSha256 = Get-Sha256 "$OutputDir\$file-universal.apk"; aabSha256 = Get-Sha256 "$OutputDir\$file.aab"
        }
        [IO.File]::WriteAllText("$OutputDir\approved-release.json", (($record | ConvertTo-Json) + "`n"), $utf8)
    }
    [IO.File]::WriteAllText("$OutputDir\README.md", (($lines -join "`n") + "`n"), $utf8)
    $sums = Get-ChildItem -LiteralPath $OutputDir -Recurse -File | Sort-Object FullName | ForEach-Object { "$(Get-Sha256 $_.FullName) *$($_.FullName.Substring($OutputDir.Length + 1) -replace '\\', '/')" }
    [IO.File]::WriteAllText("$OutputDir\SHA256SUMS.txt", (($sums -join "`n") + "`n"), $utf8)
    $done = $true
    Write-Host "`nDone, unsigned: $OutputDir" -ForegroundColor Green
    ($badging -split "`n") -match '^uses-permission' | Out-Host
} finally {
    Set-Location -LiteralPath $place
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    if (-not $done) { Write-Host 'STOPPED. No finished build was kept.' -ForegroundColor Red }
}
