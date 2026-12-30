<#
.SYNOPSIS
Signs an approved, unsigned Cliply release on this computer and verifies the result.

.DESCRIPTION
Run it in your own terminal. It asks for the passwords with masked input.

It never publishes, uploads, installs, tags or pushes anything, and never changes the
unsigned files. Passwords are not written to files, logs, history or command lines.
They are held in memory and handed to each Java signing tool through that one
process's private environment. The keystore is used where it is and never copied.
key.properties is not read.

The release to sign is the one in tool\approved-release.json. That file must be committed,
so an approval always has an author, a date and a reviewable change. This script needs no
change for a new version. build-unsigned.ps1 makes the unsigned files, kept beside the
repository in cliply-releases\<version>:

  unsigned\  Cliply-<version>-<code>-UNSIGNED.aab
             Cliply-<version>-<code>-UNSIGNED-universal.apk
             SHA256SUMS.txt, README.md (must name the source commit)
             debug-symbols\ with apk\, aab\ and mapping.txt
  signed\    Created by this script

.PARAMETER CheckOnly
Runs every check that needs no password, then stops. Nothing is signed.

.PARAMETER Alias
Key alias to use. Normally not needed: the alias is found by its certificate.
#>
[CmdletBinding()]
param(
    [string]$SigningDir,
    [string]$UnsignedDir,
    [string]$OutputDir,
    [string]$Alias,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$Repo = Split-Path -Parent $PSScriptRoot

# The approved release. The build files do not record their commit, so the approved
# checksums are what tie them to it.
$Record = Join-Path $PSScriptRoot 'approved-release.json'
$approved = Get-Content -LiteralPath $Record -Raw | ConvertFrom-Json
$Release = @{ Package = 'com.techbysh.cliply' }
foreach ($part in @('Commit', '^[0-9a-f]{40}$'), @('Version', '^\d+\.\d+\.\d+$'), @('VersionCode', '^\d+$'), @('ApkSha256', '^[0-9a-f]{64}$'), @('AabSha256', '^[0-9a-f]{64}$')) {
    $value = $approved.PSObject.Properties[$part[0]]
    if (-not $value -or [string]$value.Value -cnotmatch $part[1]) { throw "approved-release.json has no valid $($part[0])." }
    $Release[$part[0]] = [string]$value.Value
}
# Upload certificate shown in Play Console. Public, not a secret.
$UploadCertificate = '21D57870009F9F98899E70CBBDB104F9C1EF80AE321E7529B6A62C9BDB9FE1F0'

$Name = "Cliply-$($Release.Version)-$($Release.VersionCode)"
if (-not $SigningDir)  { $SigningDir = Join-Path $Repo '.signing' }
$ReleaseDir = Join-Path (Split-Path -Parent $Repo) "cliply-releases\$($Release.Version)"
if (-not $UnsignedDir) { $UnsignedDir = Join-Path $ReleaseDir 'unsigned' }
if (-not $OutputDir)   { $OutputDir = Join-Path $ReleaseDir 'signed' }
$SigningDir  = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($SigningDir).TrimEnd('\')
$UnsignedDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($UnsignedDir).TrimEnd('\')
$OutputDir   = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir).TrimEnd('\')

$Keystore    = Join-Path $SigningDir 'cliply-release-key.jks'
$Certificate = Join-Path $SigningDir 'upload_certificate.pem'
$UnsignedApk = Join-Path $UnsignedDir "$Name-UNSIGNED-universal.apk"
$UnsignedAab = Join-Path $UnsignedDir "$Name-UNSIGNED.aab"
$Symbols     = Join-Path $UnsignedDir 'debug-symbols'

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$Latin1 = [Text.Encoding]::GetEncoding(28591)
$Checks = New-Object System.Collections.Generic.List[string]
$script:StorePassword = $null
$script:KeyPassword = $null

function Pass([string]$Text) { $Checks.Add($Text); Write-Host "  OK  $Text" -ForegroundColor Green }
function Assert($Condition, [string]$Text, [string]$Problem) {
    if (-not $Condition) { throw $Problem }
    Pass $Text
}
function Get-Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

function Get-PlainText([Security.SecureString]$Secret) {
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secret)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}

# Runs a program without a shell. With -WithPasswords, only that process receives them.
function Invoke-Tool([string]$File, [string[]]$Arguments, [switch]$WithPasswords) {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $File
    $start.Arguments = (@($Arguments) | ForEach-Object { if ($_ -match '[\s]') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true   # Closed below, so no tool can stop to ask.
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($variable in 'JAVA_TOOL_OPTIONS', '_JAVA_OPTIONS', 'JDK_JAVA_OPTIONS') { $start.EnvironmentVariables.Remove($variable) }
    if ($WithPasswords) {
        $start.EnvironmentVariables['CLIPLY_STORE_PASSWORD'] = Get-PlainText $script:StorePassword
        $start.EnvironmentVariables['CLIPLY_KEY_PASSWORD'] = Get-PlainText $(if ($script:KeyPassword) { $script:KeyPassword } else { $script:StorePassword })
    }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $start
    try {
        [void]$process.Start()
        $process.StandardInput.Close()
        $errors = $process.StandardError.ReadToEndAsync()
        $output = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        [pscustomobject]@{ Code = $process.ExitCode; Out = $output; All = $output + $errors.Result }
    } finally {
        $start.EnvironmentVariables.Clear()
        $process.Dispose()
    }
}

function Read-Entry($Archive, [string]$EntryName) {
    $entry = $Archive.GetEntry($EntryName)
    if (-not $entry) { throw "$EntryName is missing from the archive." }
    $stream = $entry.Open(); $memory = New-Object IO.MemoryStream
    try { $stream.CopyTo($memory); , $memory.ToArray() } finally { $stream.Dispose(); $memory.Dispose() }
}

# The GNU build ID that a native library shares with its symbol file.
function Get-BuildId([byte[]]$Bytes) {
    $text = $Latin1.GetString($Bytes)
    foreach ($length in 16, 20, 8) {
        $header = "$([char]4)`0`0`0$([char]$length)`0`0`0$([char]3)`0`0`0GNU`0"
        $at = $text.IndexOf($header, [StringComparison]::Ordinal)
        if ($at -ge 0) { return [BitConverter]::ToString($Bytes, $at + $header.Length, $length) }
    }
    throw 'A native library or symbol file has no build ID.'
}

function Get-PackageLine([string]$Path) {
    $result = Invoke-Tool $Aapt2 @('dump', 'badging', $Path)
    if ($result.Code -ne 0) { throw "aapt2 could not read $(Split-Path -Leaf $Path)." }
    $result.Out
}

# aapt2 cannot read a bundle, so its manifest is repacked as an APK first.
function Get-BundlePackageLine([string]$Aab, [string]$Work) {
    $proto = Join-Path $Work 'proto.apk'; $binary = Join-Path $Work 'base.apk'
    $source = [IO.Compression.ZipFile]::OpenRead($Aab)
    $target = [IO.Compression.ZipFile]::Open($proto, 'Create')
    try {
        foreach ($entry in $source.Entries) {
            $to = switch -Regex ($entry.FullName) {
                '^base/manifest/AndroidManifest\.xml$' { 'AndroidManifest.xml' }
                '^base/(resources\.pb|res/.+)$'        { $Matches[1] }
            }
            if (-not $to) { continue }
            $in = $entry.Open(); $out = $target.CreateEntry($to).Open()
            try { $in.CopyTo($out) } finally { $out.Dispose(); $in.Dispose() }
        }
    } finally { $target.Dispose(); $source.Dispose() }
    $result = Invoke-Tool $Aapt2 @('convert', '--output-format', 'binary', '-o', $binary, $proto)
    if ($result.Code -ne 0) { throw 'aapt2 could not read the bundle manifest.' }
    Get-PackageLine $binary
}

function Test-Package([string]$Badging, [string]$Kind) {
    $expected = "package: name='$($Release.Package)' versionCode='$($Release.VersionCode)' versionName='$($Release.Version)'"
    Assert ($Badging.Contains($expected)) "${Kind}: $($Release.Package), version $($Release.Version), code $($Release.VersionCode)" "The $Kind has the wrong package or version."
    Assert ($Badging -notmatch 'application-debuggable|testOnly') "${Kind}: release configuration, not debuggable" "The $Kind is a debug or test build."
}

# Every library, both builds, plus the Java and Kotlin mapping.
function Test-Symbols([string]$Path, [string]$Kind, [string]$LibraryRoot, [string]$DexName) {
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($pair in @('arm64-v8a', 'arm64'), @('armeabi-v7a', 'arm'), @('x86_64', 'x64')) {
            $library = Get-BuildId (Read-Entry $archive "$LibraryRoot$($pair[0])/libapp.so")
            $symbol = Get-BuildId ([IO.File]::ReadAllBytes((Join-Path $Symbols "$($Kind.ToLowerInvariant())\app.android-$($pair[1]).symbols")))
            if ($library -ne $symbol) { throw "The $Kind debug symbols do not match for $($pair[0])." }
        }
        $id = [regex]::Match(((Get-Content -LiteralPath (Join-Path $Symbols 'mapping.txt') -TotalCount 20) -join "`n"), 'pg_map_id: (\w+)').Groups[1].Value
        if (-not $id -or $Latin1.GetString((Read-Entry $archive $DexName)).IndexOf($id, [StringComparison]::Ordinal) -lt 0) { throw "mapping.txt does not match the $Kind." }
    } finally { $archive.Dispose() }
    Pass "${Kind}: debug symbols match for all three processor types, and mapping.txt matches"
}

# Reads every entry, so it also proves that the archive is intact.
function Test-SameContent([string]$Before, [string]$After, [string]$Kind) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $old = [IO.Compression.ZipFile]::OpenRead($Before); $new = $null
    try {
        $new = [IO.Compression.ZipFile]::OpenRead($After)
        $hashes = @{}
        foreach ($entry in $new.Entries) {
            if ($hashes.ContainsKey($entry.FullName)) { throw "The signed $Kind has a duplicate entry." }
            $stream = $entry.Open(); try { $hashes[$entry.FullName] = [BitConverter]::ToString($sha.ComputeHash($stream)) } finally { $stream.Dispose() }
        }
        foreach ($entry in $old.Entries) {
            $stream = $entry.Open(); try { $hash = [BitConverter]::ToString($sha.ComputeHash($stream)) } finally { $stream.Dispose() }
            if ($hashes[$entry.FullName] -ne $hash) { throw "The signed $Kind differs from the approved one: $($entry.FullName)" }
            $hashes.Remove($entry.FullName)
        }
        $extra = @($hashes.Keys | Where-Object { $_ -notmatch '^META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC))$' })
        if ($extra) { throw "The signed $Kind has unexpected files." }
    } finally { if ($new) { $new.Dispose() }; $old.Dispose(); $sha.Dispose() }
    Pass "${Kind}: archive is intact, and only signature files were added"
}

function Test-UnsignedHashes {
    foreach ($file in @($UnsignedApk, $Release.ApkSha256), @($UnsignedAab, $Release.AabSha256)) {
        if ((Get-Sha256 $file[0]) -ne $file[1]) { throw "$(Split-Path -Leaf $file[0]) is not the approved build. Its checksum differs." }
    }
}

function Get-CertificateSha256([string]$Pem) {
    $body = [regex]::Match($Pem, '-----BEGIN CERTIFICATE-----([^-]+)-----END CERTIFICATE-----').Groups[1].Value
    if (-not $body) { throw 'No certificate was found.' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash([Convert]::FromBase64String(($body -replace '\s')))) -replace '-' } finally { $sha.Dispose() }
}

# Aliases of private keys whose certificate is the approved one. Null: could not open.
function Find-Aliases {
    $common = @('-J-Duser.language=en', '-keystore', $Keystore, '-storepass:env', 'CLIPLY_STORE_PASSWORD')
    $list = Invoke-Tool $Keytool (@('-list', '-v') + $common) -WithPasswords
    if ($list.Code -ne 0) { return $null }
    $all = @([regex]::Matches($list.Out, '(?m)^Alias name: (.+?)\r?\n(?:.*\r?\n){0,3}?Entry type: PrivateKeyEntry') | ForEach-Object { $_.Groups[1].Value })
    $good = @($all | Where-Object {
        $export = Invoke-Tool $Keytool (@('-exportcert', '-rfc', '-alias', $_) + $common) -WithPasswords
        $export.Code -eq 0 -and (Get-CertificateSha256 $export.Out) -eq $UploadCertificate
    })
    [pscustomobject]@{ All = $all; Good = $good }
}

$staging = $null
$failed = $true
try {
    Write-Host "`nCliply $($Release.Version) ($($Release.VersionCode)) local release signing`n"
    Write-Host 'Checking tools and files'

    $missing = @($Keystore, $Certificate, $UnsignedApk, $UnsignedAab, (Join-Path $Symbols 'mapping.txt'), (Join-Path $UnsignedDir 'SHA256SUMS.txt') | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
    if ($missing) { throw "Missing:`n  $($missing -join "`n  ")" }
    if (Test-Path -LiteralPath $OutputDir) { throw "The output folder already exists: $OutputDir`nMove or rename it first. Nothing is overwritten." }
    if (("$OutputDir\").StartsWith("$Repo\", [StringComparison]::OrdinalIgnoreCase)) { throw 'The output folder must be outside the Git repository.' }

    $java = @($env:JAVA_HOME, "$env:ProgramFiles\Android\Android Studio\jbr") | Where-Object { $_ -and (Test-Path "$_\bin\jarsigner.exe") -and (Test-Path "$_\bin\keytool.exe") } | Select-Object -First 1
    if (-not $java) { throw 'No Java development kit was found. Set JAVA_HOME.' }
    $Keytool = "$java\bin\keytool.exe"; $Jarsigner = "$java\bin\jarsigner.exe"; $JavaExe = "$java\bin\java.exe"
    $tools = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk") | Where-Object { $_ -and (Test-Path "$_\build-tools") } |
        ForEach-Object { Get-ChildItem "$_\build-tools" -Directory } | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' -and [version]$_.Name -ge [version]'35.0.0' -and (Test-Path "$($_.FullName)\lib\apksigner.jar") } |
        Sort-Object { [version]$_.Name } | Select-Object -Last 1
    if (-not $tools) { throw 'Android build-tools 35 or later were not found. Set ANDROID_HOME.' }
    $Aapt2 = "$($tools.FullName)\aapt2.exe"; $Zipalign = "$($tools.FullName)\zipalign.exe"; $ApkSigner = "$($tools.FullName)\lib\apksigner.jar"
    $git = (Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $git) { throw 'Git was not found.' }

    if (("$SigningDir\").StartsWith("$Repo\", [StringComparison]::OrdinalIgnoreCase)) {
        foreach ($file in $Keystore, $Certificate, (Join-Path $SigningDir 'key.properties')) {
            if ((Invoke-Tool $git @('-C', $Repo, 'check-ignore', '-q', $file)).Code -ne 0) { throw "Git does not ignore $file." }
        }
    }
    $tracked = (Invoke-Tool $git @('-C', $Repo, 'ls-files')).Out -split "`n" | Where-Object { $_ -match '(^|/)\.signing/|\.(jks|keystore|p12|pfx)$|(^|/)key\.properties$' }
    Assert (-not $tracked) 'Signing files are ignored by Git and not tracked' "Git tracks signing files: $($tracked -join ', ')"

    $kept = Invoke-Tool $git @('-C', $Repo, 'ls-files', '--error-unmatch', $Record)
    $changed = Invoke-Tool $git @('-C', $Repo, 'status', '--porcelain', '--', $Record)
    Assert ($kept.Code -eq 0 -and $changed.Code -eq 0 -and -not $changed.Out.Trim()) 'The approval record is committed and unchanged' 'tool\approved-release.json is not committed, or was changed since. Commit the approval first.'

    $pubspec = Invoke-Tool $git @('-C', $Repo, 'show', "$($Release.Commit):pubspec.yaml")
    Assert ($pubspec.Code -eq 0 -and $pubspec.Out -match "(?m)^version: $([regex]::Escape("$($Release.Version)+$($Release.VersionCode)"))\s*$") "Source commit $($Release.Commit) has this version" 'The approved commit is missing or has another version.'
    $readme = Join-Path $UnsignedDir 'README.md'
    Assert ((Test-Path -LiteralPath $readme) -and (Get-Content -LiteralPath $readme -Raw).Contains($Release.Commit)) 'The release folder names the same commit' 'The release folder does not name the approved commit.'

    Test-UnsignedHashes
    foreach ($line in Get-Content -LiteralPath (Join-Path $UnsignedDir 'SHA256SUMS.txt') | Where-Object { $_ }) {
        if ($line -notmatch '^([0-9a-f]{64}) [ *](.+)$' -or (Get-Sha256 (Join-Path $UnsignedDir $Matches[2])) -ne $Matches[1]) { throw "SHA256SUMS.txt does not match: $line" }
    }
    Pass 'Unsigned files match the approved checksums'
    Assert ((Get-CertificateSha256 (Get-Content -LiteralPath $Certificate -Raw)) -eq $UploadCertificate) 'upload_certificate.pem matches the Play Console upload certificate' 'upload_certificate.pem has the wrong fingerprint. Stopped.'

    if ($CheckOnly) { Write-Host "`nAll checks that need no password passed. Nothing was signed."; $failed = $false; return }

    Write-Host "`nPasswords are hidden as you type."
    for ($try = 1; ; $try++) {
        $script:StorePassword = Read-Host 'Keystore password' -AsSecureString
        $found = if ($script:StorePassword.Length) { Find-Aliases } else { $null }
        if ($found) { break }
        $script:StorePassword.Dispose()
        if ($try -ge 3) { throw 'The keystore could not be opened. Check the password.' }
        Write-Host '  The keystore did not open. Try again.' -ForegroundColor Yellow
    }
    if (-not $found.Good) { throw 'No private key in this keystore has the Play Console upload certificate. Stopped before signing.' }
    if ($Alias) {
        if ($found.Good -notcontains $Alias) { throw "The alias '$Alias' is missing or has the wrong certificate. Stopped before signing." }
    } elseif ($found.Good.Count -eq 1) { $Alias = $found.Good[0] }
    else {
        $Alias = Read-Host "Several keys match ($($found.Good -join ', ')). Alias to use"
        if ($found.Good -notcontains $Alias) { throw 'That alias is not in the list.' }
    }
    Pass "Private key '$Alias' has the Play Console upload certificate"
    $script:KeyPassword = Read-Host 'Key password (press Enter if it is the same)' -AsSecureString
    if (-not $script:KeyPassword.Length) { $script:KeyPassword.Dispose(); $script:KeyPassword = $null }

    Write-Host "`nSigning"
    $partial = "$OutputDir.partial-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    [void](New-Item -ItemType Directory -Path $partial)
    $staging = $partial
    $apk = Join-Path $staging "$Name.apk"; $aab = Join-Path $staging "$Name.aab"

    $result = Invoke-Tool $JavaExe @('-jar', $ApkSigner, 'sign', '--v4-signing-enabled', 'false', '--ks', $Keystore, '--ks-key-alias', $Alias,
        '--ks-pass', 'env:CLIPLY_STORE_PASSWORD', '--key-pass', 'env:CLIPLY_KEY_PASSWORD', '--out', $apk, $UnsignedApk) -WithPasswords
    if ($result.Code -ne 0) { throw 'The APK could not be signed. The key password is probably wrong.' }
    $result = Invoke-Tool $Jarsigner @('-J-Duser.language=en', '-keystore', $Keystore, '-storepass:env', 'CLIPLY_STORE_PASSWORD', '-keypass:env', 'CLIPLY_KEY_PASSWORD',
        '-sigalg', 'SHA256withRSA', '-digestalg', 'SHA-256', '-signedjar', $aab, $UnsignedAab, $Alias) -WithPasswords
    if ($result.Code -ne 0) { throw 'The AAB could not be signed.' }
    $script:StorePassword.Dispose(); $script:StorePassword = $null
    if ($script:KeyPassword) { $script:KeyPassword.Dispose(); $script:KeyPassword = $null }

    Write-Host 'Verifying the signed files'
    $verify = Invoke-Tool $JavaExe @('-jar', $ApkSigner, 'verify', '--verbose', '--print-certs', $apk)
    $digests = @([regex]::Matches($verify.Out, '(?m)certificate SHA-256 digest: ([0-9a-f]{64})') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    Assert ($verify.Code -eq 0 -and $verify.Out -match 'v2 scheme[^\r\n]*: true') 'APK: signature is valid (scheme v2 or later)' 'The APK signature is not valid.'
    Assert ($digests.Count -eq 1 -and $digests[0] -eq $UploadCertificate) 'APK: signed with the upload certificate' 'The APK has the wrong certificate.'

    $verify = Invoke-Tool $Jarsigner @('-J-Duser.language=en', '-verify', $aab)
    Assert ($verify.Code -eq 0 -and $verify.Out -match '(?m)^jar verified' -and $verify.All -notmatch 'unsigned entries') 'AAB: signature is valid and covers every file' 'The AAB signature is not valid.'
    $printed = Invoke-Tool $Keytool @('-J-Duser.language=en', '-printcert', '-jarfile', $aab)
    $digests = @([regex]::Matches($printed.Out, 'SHA256: ([0-9A-F:]{95})') | ForEach-Object { $_.Groups[1].Value -replace ':' } | Select-Object -Unique)
    Assert ($digests.Count -eq 1 -and $digests[0] -eq $UploadCertificate) 'AAB: signed with the upload certificate' 'The AAB has the wrong certificate.'

    $work = Join-Path $staging 'work'; [void](New-Item -ItemType Directory -Path $work)
    Test-Package (Get-PackageLine $apk) 'APK'
    Test-Package (Get-BundlePackageLine $aab $work) 'AAB'
    Remove-Item -LiteralPath $work -Recurse -Force
    Assert ((Invoke-Tool $Zipalign @('-c', '-P', '16', '4', $apk)).Code -eq 0) 'APK: aligned, including 16 KB pages' 'The APK is not aligned.'
    Test-SameContent $UnsignedApk $apk 'APK'
    Test-SameContent $UnsignedAab $aab 'AAB'
    Test-Symbols $apk 'APK' 'lib/' 'classes.dex'
    Test-Symbols $aab 'AAB' 'base/lib/' 'base/dex/classes.dex'
    Test-UnsignedHashes
    Pass 'The original unsigned files are unchanged'

    Copy-Item -LiteralPath $Symbols -Destination (Join-Path $staging 'debug-symbols') -Recurse
    $utf8 = New-Object Text.UTF8Encoding($false)
    $colons = ($UploadCertificate -replace '(..)(?!$)', '$1:')
    $javaVersion = ((Invoke-Tool $JavaExe @('-version')).All -split "`r?`n")[0]
    $report = @(
        "# Cliply $($Release.Version) ($($Release.VersionCode)): signed release", '',
        'Signed on the owner''s computer. Not published, uploaded or installed by the signing script.', '',
        '| | |', '|---|---|',
        "| Google Play bundle | ``$Name.aab`` |", "| APK for direct installation | ``$Name.apk`` |",
        "| Package | ``$($Release.Package)`` |", "| Version | $($Release.Version), version code $($Release.VersionCode) |",
        "| Source commit | ``$($Release.Commit)`` |", "| Signing certificate, SHA-256 | ``$colons`` |",
        "| Signed at | $([DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm')) UTC |",
        "| Tools | Android build-tools $($tools.Name); $($javaVersion -replace '\|') |",
        "| AAB, SHA-256 | ``$(Get-Sha256 $aab)`` |", "| APK, SHA-256 | ``$(Get-Sha256 $apk)`` |",
        "| Unsigned AAB, SHA-256 | ``$($Release.AabSha256)`` |", "| Unsigned APK, SHA-256 | ``$($Release.ApkSha256)`` |", '',
        '## Checks passed', '') + @($Checks | ForEach-Object { "- $_" }) + @('',
        'The build files do not record their commit. The link to it is the approved checksum of each unsigned file.', '',
        'Google Play signs the app again with its own key, so an app installed from Google Play has a different certificate from this APK.', '',
        'Keep `debug-symbols` private. It is needed to read crash reports.')
    [IO.File]::WriteAllText((Join-Path $staging 'SIGNING-REPORT.md'), (($report -join "`n") + "`n"), $utf8)
    $sums = Get-ChildItem -LiteralPath $staging -Recurse -File | Sort-Object FullName | ForEach-Object { "$(Get-Sha256 $_.FullName) *$($_.FullName.Substring($staging.Length + 1) -replace '\\', '/')" }
    [IO.File]::WriteAllText((Join-Path $staging 'SHA256SUMS.txt'), (($sums -join "`n") + "`n"), $utf8)

    Move-Item -LiteralPath $staging -Destination $OutputDir
    $staging = $null
    $failed = $false
    Write-Host "`nDone. Signed and verified:`n  $OutputDir" -ForegroundColor Green
    Write-Host 'Nothing was uploaded, published or installed.'
} catch {
    Write-Host "`nSTOPPED: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'No signed files were kept.'
} finally {
    # Also runs after Ctrl+C.
    foreach ($secret in $script:StorePassword, $script:KeyPassword) { if ($secret) { $secret.Dispose() } }
    $script:StorePassword = $null; $script:KeyPassword = $null
    if ($staging -and (Test-Path -LiteralPath $staging)) { Remove-Item -LiteralPath $staging -Recurse -Force }
}
if ($failed) { exit 1 }
