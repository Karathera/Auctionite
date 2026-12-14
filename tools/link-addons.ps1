# Links every Auctionite* addon folder of this repo into Interface\AddOns of every installed WoW version
# (_retail_, _classic_, _classic_era_, ...), so the game runs the working copy. PowerShell version of
# link-addons.sh, for Windows; runs in Windows PowerShell 5.1 and PowerShell 7.
#
# Usage: tools\link-addons.ps1 add|remove|status
#   add     create missing links, replace links that point elsewhere, skip links that are already right
#   remove  delete links that point into this repo; anything else is left alone
#   status  show each link per WoW version, and every Auctionite* entry this repo has no addon for (a removed
#           module, a link into an old copy) as stale; read-only
#
# If scripts are blocked: powershell -ExecutionPolicy Bypass -File tools\link-addons.ps1 status

param(
    [Parameter(Position = 0)]
    [string]$Command
)

# World of Warcraft folder, the one that holds _retail_, _classic_, ... Leave empty to be asked.
$WowDir = ""

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

function Stop-Script([string]$message, [int]$code) {
    [Console]::Error.WriteLine($message)
    exit $code
}

# WARN: Windows PowerShell 5.1 has no $IsWindows. On Windows the links are directory junctions, which need
# neither admin rights nor Developer Mode; symbolic links would. Other systems get symbolic links.
$OnWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
$LinkType = if ($OnWindows) { "Junction" } else { "SymbolicLink" }

function Get-WowDir {
    $dir = $script:WowDir
    if (-not $dir) { $dir = Read-Host "World of Warcraft folder" }
    $dir = $dir.Trim().Trim('"').TrimEnd('\', '/')
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        Stop-Script "not a folder: $dir" 1
    }
    if (-not (Get-ChildItem -LiteralPath $dir -Directory | Where-Object { $_.Name -match '^_.+_$' })) {
        Stop-Script "no WoW version folders (_retail_, _classic_, ...) in $dir" 1
    }
    return (Resolve-Path -LiteralPath $dir).Path
}

function Get-Addons {
    Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $_.Name -like "Auctionite*" }
}

function Get-Versions([string]$wow) {
    Get-ChildItem -LiteralPath $wow -Directory | Where-Object { $_.Name -match '^_.+_$' }
}

# WARN: the folder may be spelled AddOns or Addons. Windows does not care, but the case-sensitive Linux
# script does, so the existing spelling is reused; a new folder is created as AddOns.
function Get-AddonsDir([string]$version) {
    $interface = Join-Path $version "Interface"
    if (Test-Path -LiteralPath $interface -PathType Container) {
        $found = Get-ChildItem -LiteralPath $interface -Directory | Where-Object { $_.Name -eq "AddOns" } |
            Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return (Join-Path $interface "AddOns")
}

# The item at $path when it is a link (junction or symbolic link), else $null.
function Get-Link([string]$path) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType) { return $item }
    return $null
}

function Get-LinkTarget($item) {
    $target = @($item.Target)[0]
    if (-not $target) { return "" }
    # WARN: a relative symbolic link target is relative to the link's folder.
    if (-not [System.IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path $item.FullName) $target }
    return [System.IO.Path]::GetFullPath($target).TrimEnd('\', '/')
}

function Test-PointsTo([string]$link, [string]$source) {
    $item = Get-Link $link
    if (-not $item) { return $false }
    return (Get-LinkTarget $item) -eq [System.IO.Path]::GetFullPath($source).TrimEnd('\', '/')
}

# WARN: deletes only the link itself. Remove-Item on a junction can recurse into the target in Windows
# PowerShell 5.1, which would delete the repo's files; Directory.Delete without recursion removes the link.
function Remove-Link([string]$link) {
    [System.IO.Directory]::Delete($link, $false)
}

# Auctionite* entries in an AddOns folder that this repo has no addon for. -like and -notcontains ignore case,
# as WoW does with addon names.
function Get-Stale([string]$target) {
    if (-not (Test-Path -LiteralPath $target -PathType Container)) { return }
    $known = @(Get-Addons | ForEach-Object { $_.Name })
    Get-ChildItem -LiteralPath $target -Force |
        Where-Object { $_.Name -like "Auctionite*" -and $known -notcontains $_.Name }
}

function Invoke-Add([string]$wow) {
    foreach ($version in Get-Versions $wow) {
        $target = Get-AddonsDir $version.FullName
        if (-not (Test-Path -LiteralPath $target -PathType Container)) {
            New-Item -ItemType Directory -Path $target | Out-Null
            Write-Output "created    $target"
        }
        foreach ($source in Get-Addons) {
            $link = Join-Path $target $source.Name
            $existing = Get-Link $link
            if (Test-PointsTo $link $source.FullName) {
                Write-Output "unchanged  $link"
            } elseif ($existing) {
                $was = Get-LinkTarget $existing
                Remove-Link $link
                New-Item -ItemType $LinkType -Path $link -Target $source.FullName | Out-Null
                Write-Output "replaced   $link (was $was)"
            } elseif (Test-Path -LiteralPath $link) {
                Write-Warning "skipped    ${link}: real folder or file, not a link; remove it by hand"
            } else {
                New-Item -ItemType $LinkType -Path $link -Target $source.FullName | Out-Null
                Write-Output "linked     $link"
            }
        }
    }
}

function Invoke-Remove([string]$wow) {
    foreach ($version in Get-Versions $wow) {
        $target = Get-AddonsDir $version.FullName
        foreach ($source in Get-Addons) {
            $link = Join-Path $target $source.Name
            $existing = Get-Link $link
            if (Test-PointsTo $link $source.FullName) {
                Remove-Link $link
                Write-Output "removed    $link"
            } elseif ($existing) {
                Write-Output "skipped    ${link}: points to $(Get-LinkTarget $existing), not this repo"
            }
        }
    }
}

function Invoke-Status([string]$wow) {
    foreach ($version in Get-Versions $wow) {
        $target = Get-AddonsDir $version.FullName
        Write-Output "$($version.Name)  $target"
        foreach ($source in Get-Addons) {
            $link = Join-Path $target $source.Name
            $existing = Get-Link $link
            if (Test-PointsTo $link $source.FullName) {
                Write-Output "  linked     $($source.Name)"
            } elseif ($existing) {
                Write-Output "  other      $($source.Name) -> $(Get-LinkTarget $existing)"
            } elseif (Test-Path -LiteralPath $link) {
                Write-Output "  real       $($source.Name) (not a link)"
            } else {
                Write-Output "  missing    $($source.Name)"
            }
        }
        foreach ($entry in Get-Stale $target) {
            if ($entry.LinkType) {
                Write-Output "  stale      $($entry.Name) -> $(Get-LinkTarget $entry) (no such addon in this repo)"
            } else {
                Write-Output "  stale      $($entry.Name) (not a link; no such addon in this repo)"
            }
        }
    }
}

switch ($Command) {
    "add" { Invoke-Add (Get-WowDir) }
    "remove" { Invoke-Remove (Get-WowDir) }
    "status" { Invoke-Status (Get-WowDir) }
    default { Stop-Script "usage: tools\link-addons.ps1 add|remove|status" 2 }
}
