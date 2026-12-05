# Sets the Auctionite version in every addon toc (## Version) and in the test harness. Does not commit or tag.
# PowerShell version of bump-version.sh, for Windows; runs in Windows PowerShell 5.1 and PowerShell 7.
#
# Usage: tools\bump-version.ps1 major|minor|bugfix ...
#        tools\bump-version.ps1 set X.Y.Z
#        tools\bump-version.ps1 status
#   major, minor, bugfix  raise that part by one and set the parts after it to 0; several can be given and are
#                         applied in that order, whatever order they are typed in (from 0.5.2: minor gives 0.6.0,
#                         minor bugfix gives 0.6.1); patch is the same as bugfix
#   set X.Y.Z             set the version to X.Y.Z
#   status                show the version in each file, read-only
#
# Refuses to change anything when the files disagree or a version is not X.Y.Z.
# If scripts are blocked: powershell -ExecutionPolicy Bypass -File tools\bump-version.ps1 status

param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Arguments = @()
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Harness = "tests/harness.lua"
$TocPattern = '(?m)^(## Version:[ \t]*)(\S+)([ \t]*)$'
$HarnessPattern = '(if f == "Version" then return ")([^"]*)(" end)'
# WARN: Windows PowerShell 5.1 writes UTF-8 with a BOM by default; the files are UTF-8 without one.
$Utf8 = New-Object System.Text.UTF8Encoding $false

function Stop-Script([string]$message, [int]$code) {
    [Console]::Error.WriteLine($message)
    exit $code
}

function Show-Usage {
    $lines = Get-Content -LiteralPath $PSCommandPath | Select-Object -Skip 3 -First 8
    Stop-Script (($lines | ForEach-Object { $_ -replace '^# ?', '' }) -join [Environment]::NewLine) 2
}

# Paths relative to the repo, with forward slashes: every addon toc with a version, then the harness.
function Get-VersionFiles {
    $files = @()
    foreach ($dir in Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $_.Name -like "Auctionite*" } |
            Sort-Object Name) {
        foreach ($toc in Get-ChildItem -LiteralPath $dir.FullName -Filter "*.toc" -File | Sort-Object Name) {
            if ([IO.File]::ReadAllText($toc.FullName) -match $TocPattern) {
                $files += "$($dir.Name)/$($toc.Name)"
            }
        }
    }
    return $files + $Harness
}

function Get-Pattern([string]$file) {
    if ($file -eq $Harness) { return $HarnessPattern }
    return $TocPattern
}

function Get-FileVersion([string]$file) {
    $text = [IO.File]::ReadAllText((Join-Path $Root $file))
    $match = [regex]::Match($text, (Get-Pattern $file))
    if ($match.Success) { return $match.Groups[2].Value }
    return $null
}

function Show-Status {
    $versions = @()
    foreach ($file in Get-VersionFiles) {
        $version = Get-FileVersion $file
        if (-not $version) { $version = "(none)" }
        Write-Output ("{0,-48} {1}" -f $file, $version)
        $versions += $version
    }
    if (@($versions | Sort-Object -Unique).Count -ne 1) { Stop-Script "the files disagree" 1 }
}

# The one version every file holds; stops the script when they disagree or it is not X.Y.Z.
function Get-CurrentVersion {
    $found = $null
    foreach ($file in Get-VersionFiles) {
        $version = Get-FileVersion $file
        if (-not $version) { Stop-Script "no version in $file" 1 }
        if ($null -eq $found) {
            $found = $version
        } elseif ($version -ne $found) {
            Stop-Script "the files disagree ($found, $version in $file); fix them first, see: status" 1
        }
    }
    if ($found -notmatch '^\d+\.\d+\.\d+$') { Stop-Script "version $found is not X.Y.Z" 1 }
    return $found
}

function Set-FileVersion([string]$file, [string]$old, [string]$new) {
    $path = Join-Path $Root $file
    $text = [IO.File]::ReadAllText($path)
    $text = [regex]::Replace($text, (Get-Pattern $file), {
            param($m)
            if ($m.Groups[2].Value -eq $old) { return $m.Groups[1].Value + $new + $m.Groups[3].Value }
            return $m.Value
        })
    [IO.File]::WriteAllText($path, $text, $Utf8)
    if ((Get-FileVersion $file) -ne $new) { Stop-Script "could not write $new to $file" 1 }
    Write-Output "${file}: $old -> $new"
}

function Set-Version([string]$old, [string]$new) {
    if ($old -eq $new) {
        Write-Output "already $new; nothing changed"
        return
    }
    foreach ($file in Get-VersionFiles) { Set-FileVersion $file $old $new }
}

if ($Arguments.Count -eq 0) { Show-Usage }

switch ($Arguments[0]) {
    "status" {
        if ($Arguments.Count -ne 1) { Show-Usage }
        Show-Status
    }
    "set" {
        if ($Arguments.Count -ne 2) { Show-Usage }
        if ($Arguments[1] -notmatch '^\d+\.\d+\.\d+$') { Stop-Script "not X.Y.Z: $($Arguments[1])" 2 }
        Set-Version (Get-CurrentVersion) $Arguments[1]
    }
    { $_ -in @("major", "minor", "bugfix", "patch") } {
        $major = $false; $minor = $false; $bugfix = $false
        foreach ($part in $Arguments) {
            switch ($part) {
                "major" { $major = $true }
                "minor" { $minor = $true }
                { $_ -in @("bugfix", "patch") } { $bugfix = $true }
                default { Show-Usage }
            }
        }
        $old = Get-CurrentVersion
        $parts = $old.Split(".") | ForEach-Object { [int64]$_ }
        if ($major) { $parts[0]++; $parts[1] = 0; $parts[2] = 0 }
        if ($minor) { $parts[1]++; $parts[2] = 0 }
        if ($bugfix) { $parts[2]++ }
        Set-Version $old ($parts -join ".")
    }
    default { Show-Usage }
}
