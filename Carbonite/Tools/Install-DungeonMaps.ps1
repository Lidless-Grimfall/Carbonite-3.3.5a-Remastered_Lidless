# Install-DungeonMaps.ps1 - part of Carbonite (Grimfall fork)
#
# Installs, updates or removes the WDM map patches in the game folder this Carbonite copy belongs to:
#   M = dungeon maps (Classic and TBC instances)          Data\<lang>\patch-<lang>-M.MPQ  (stable)
#   N = caves, mines and starting areas ("Caverns and Mines", needs M)  patch-<lang>-N.MPQ  (beta)
# The patch is downloaded from its official release page:
#   https://github.com/Trimitor/WDM-patch  (by Trimitor)
# Nothing else in the game is changed.
#
# Usage: double click Install-DungeonMaps.bat, or
#   powershell -ExecutionPolicy Bypass -File Install-DungeonMaps.ps1 [-Action Install|Update|Remove|Status] [-Patch M|N]

param(
    [ValidateSet("Menu", "Install", "Update", "Remove", "Status")]
    [string]$Action = "Menu",
    [ValidateSet("M", "N")]
    [string]$Patch = "M"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo      = "Trimitor/WDM-patch"
$ApiReleases = "https://api.github.com/repos/$Repo/releases"
$BetaFallbackTag = "2.4.5-beta"
$UserAgent = "Carbonite-DungeonMaps-Installer"

# --- Locate the game folder from this script's location: <game>\Interface\AddOns\Carbonite\Tools
$ToolsDir = $PSScriptRoot
$GameDir  = (Resolve-Path (Join-Path $ToolsDir "..\..\..\..")).Path
$DataDir  = Join-Path $GameDir "Data"

function Say($text, $color = "Gray") { Write-Host $text -ForegroundColor $color }

function Stop-WithError($text) {
    Say ""
    Say "ERROR: $text" Red
    Say ""
    if ($Action -eq "Menu") { Read-Host "Press Enter to close" | Out-Null }
    exit 1
}

if (-not (Test-Path $DataDir) -or -not (Get-ChildItem $GameDir -Filter "*.exe" -ErrorAction SilentlyContinue)) {
    Stop-WithError "This does not look like a game folder: $GameDir`nThe Tools folder must stay inside Interface\AddOns\Carbonite."
}

# --- Client language: the Data subfolder that holds locale-xxXX.MPQ
$LangDir = Get-ChildItem $DataDir -Directory | Where-Object {
    Test-Path (Join-Path $_.FullName ("locale-" + $_.Name + ".MPQ"))
} | Select-Object -First 1
if (-not $LangDir) { Stop-WithError "Could not find the client language folder (for example Data\enUS)." }
$Lang = $LangDir.Name

function Set-Patch($p) {
    $script:Patch     = $p
    $script:PatchName = "patch-$Lang-$p.MPQ"
    $script:PatchPath = Join-Path $LangDir.FullName $script:PatchName
    $script:StateFile = Join-Path $ToolsDir ($(if ($p -eq "M") { "DungeonMaps" } else { "CaveMaps" }) + ".installed.txt")
    $script:Title     = if ($p -eq "M") { "dungeon maps" } else { "cave and mine maps (beta)" }
}
Set-Patch $Patch

function Read-State {
    if (Test-Path $StateFile) {
        $s = @{}
        Get-Content $StateFile | ForEach-Object {
            if ($_ -match "^(\w+)=(.*)$") { $s[$Matches[1]] = $Matches[2] }
        }
        # The state belongs to one game folder; ignore it if this Carbonite folder was copied elsewhere.
        if ($s.file -and $s.file -ieq $PatchPath) { return $s }
    }
    return $null
}

function Get-FileSha256($path) { (Get-FileHash -Algorithm SHA256 -Path $path).Hash.ToLower() }

function Test-GameRunning {
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($GameDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    }
    return [bool]$procs
}

function Test-CustomServerPatches {
    # Custom private-server clients (for example Grimfall) ship their own patch-<letter>.mpq files,
    # which may already contain (different) dungeon maps.
    $custom = Get-ChildItem $DataDir -File | Where-Object { $_.Name -match "^patch-[a-z]\.mpq$" }
    return $custom
}

function Test-Writable($dir) {
    $probe = Join-Path $dir ("carbonite-write-test-" + [guid]::NewGuid().ToString("N") + ".tmp")
    try { [IO.File]::WriteAllText($probe, "x"); Remove-Item $probe -Force; return $true } catch { return $false }
}

function Get-LatestRelease {
    try {
        $all = Invoke-RestMethod -Uri $ApiReleases -Headers @{ "User-Agent" = $UserAgent }
    } catch {
        # GitHub API not reachable (for example rate limited): use a direct download link.
        Say "GitHub release info not available ($($_.Exception.Message)); using the direct download link." Yellow
        $url = if ($Patch -eq "M") { "https://github.com/$Repo/releases/latest/download/$PatchName" } else { "https://github.com/$Repo/releases/download/$BetaFallbackTag/$PatchName" }
        return [pscustomobject]@{ Tag = "latest"; Url = $url; Size = $null; Sha = $null; Updated = $null }
    }
    # Newest release that has this file (the M patch is in stable releases, the N patch in pre-releases).
    $rel = $null; $asset = $null
    foreach ($r in $all) {
        if ($Patch -eq "M" -and $r.prerelease) { continue }
        $a = $r.assets | Where-Object { $_.name -eq $PatchName } | Select-Object -First 1
        if ($a) { $rel = $r; $asset = $a; break }
    }
    if (-not $asset) { Stop-WithError "No WDM release has $PatchName for language $Lang." }
    $sha = $null
    if ($asset.PSObject.Properties.Name -contains "digest" -and $asset.digest -match "^sha256:(.+)$") { $sha = $Matches[1].ToLower() }
    return [pscustomobject]@{ Tag = $rel.tag_name; Url = $asset.browser_download_url; Size = [int64]$asset.size; Sha = $sha; Updated = $asset.updated_at }
}

function Show-One($p) {
    $keep = $Patch
    Set-Patch $p
    if (Test-Path $PatchPath) {
        $st = Read-State
        $ver = if ($st -and $st.tag) { $st.tag } else { "unknown (not installed by this tool)" }
        Say ("{0,-28}: installed, {1}  ({2})" -f $Title, $ver, $PatchName) Green
    } else {
        Say ("{0,-28}: not installed  ({1})" -f $Title, $PatchName) Yellow
    }
    Set-Patch $keep
}

function Show-Status {
    Say ""
    Say "Game folder : $GameDir"
    Say "Language    : $Lang"
    Show-One "M"
    Show-One "N"
    $custom = Test-CustomServerPatches
    if ($custom) {
        Say ""
        Say "Note: this client has custom server patches ($(@($custom).Count) files like $($custom[0].Name))." Yellow
        Say "      It may already have its own dungeon maps (Grimfall does). Installing WDM here is not recommended." Yellow
    }
    Say ""
}

function Install-Patch([switch]$UpdateOnly) {
    if (Test-GameRunning) { Stop-WithError "The game is running. Close the game and the launcher first." }

    $exists = Test-Path $PatchPath
    $state  = Read-State
    if ($UpdateOnly -and -not $exists) { Stop-WithError "The $Title are not installed yet. Use Install." }
    if ($Patch -eq "N" -and -not (Test-Path (Join-Path $LangDir.FullName "patch-$Lang-M.MPQ"))) {
        Stop-WithError "The cave and mine maps need the dungeon maps (patch-$Lang-M.MPQ). Install those first."
    }
    if ($exists -and -not $state) {
        Stop-WithError "$PatchName already exists but was not installed by this tool.`nIt may belong to something else, so it is left alone. Rename or remove it by hand if you want this tool to manage it."
    }

    if (-not $exists) {
        $custom = Test-CustomServerPatches
        if ($custom) {
            Say ""
            Say "WARNING: this client has custom server patches ($(@($custom).Count) files like $($custom[0].Name))." Yellow
            Say "Such clients (for example Grimfall) usually ship their own dungeon maps. WDM would replace them" Yellow
            Say "with the classic layouts, which may not match the server's instances." Yellow
            if ($Patch -eq "N") {
                Say "The cave and mine patch also replaces the zone tables (AreaTable), which can break" Yellow
                Say "custom zones of such servers. Not recommended there." Yellow
            }
            $ans = Read-Host "Install anyway? (type YES to continue)"
            if ($ans -ne "YES") { Say "Cancelled."; return }
        }
    }

    Say "Checking the latest WDM release..."
    $rel = Get-LatestRelease
    if ($exists -and $rel.Tag -ne "latest" -and $state.tag -eq $rel.Tag -and ($state.sha -eq (Get-FileSha256 $PatchPath))) {
        Say "Already up to date ($($rel.Tag))." Green
        return
    }

    if (-not (Test-Writable $LangDir.FullName)) {
        Stop-WithError "No write access to $($LangDir.FullName).`nRun Install-DungeonMaps.bat as administrator, or give your user 'Modify' rights on the game folder."
    }

    $tmp = Join-Path $env:TEMP ("wdm-" + [guid]::NewGuid().ToString("N") + ".mpq")
    $sizeText = if ($rel.Size) { "$([math]::Round($rel.Size/1MB,1)) MB, " } else { "" }
    Say "Downloading $PatchName ($sizeText$($rel.Tag))..."
    try {
        Invoke-WebRequest -Uri $rel.Url -OutFile $tmp -Headers @{ "User-Agent" = $UserAgent } -UseBasicParsing
    } catch {
        Stop-WithError "Download failed.`n$($_.Exception.Message)"
    }

    $fi = Get-Item $tmp
    $head = New-Object byte[] 4
    $fs = [IO.File]::OpenRead($tmp)
    try { [void]$fs.Read($head, 0, 4) } finally { $fs.Close() }
    $isMpq = ($head.Length -eq 4 -and $head[0] -eq 0x4D -and $head[1] -eq 0x50 -and $head[2] -eq 0x51 -and $head[3] -eq 0x1A)
    $sha = Get-FileSha256 $tmp
    if (-not $isMpq -or $fi.Length -lt 1MB -or ($rel.Size -and $fi.Length -ne $rel.Size) -or ($rel.Sha -and $rel.Sha -ne $sha)) {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        Stop-WithError "The downloaded file is not a valid MPQ or does not match the release. Nothing was changed."
    }

    if ($exists -and $state.sha -eq $sha) {
        Remove-Item $tmp -Force
        Say "Already up to date." Green
        return
    }
    Move-Item $tmp $PatchPath -Force
    @("tag=$($rel.Tag)", "sha=$sha", "file=$PatchPath", "date=$(Get-Date -Format s)") | Set-Content $StateFile -Encoding ASCII

    Say ""
    if ($exists) { Say "Updated to $($rel.Tag)." Green } else { Say "Installed $($rel.Tag)." Green }
    Say "Start the game again (a /reload is not enough) to load the $Title."
}

function Remove-Patch {
    if (Test-GameRunning) { Stop-WithError "The game is running. Close the game and the launcher first." }
    if (-not (Test-Path $PatchPath)) { Say "The $Title are not installed."; return }
    if ($Patch -eq "M" -and (Test-Path (Join-Path $LangDir.FullName "patch-$Lang-N.MPQ"))) {
        Stop-WithError "Remove the cave and mine maps first, they need the dungeon maps."
    }
    if (-not (Read-State)) {
        Stop-WithError "$PatchName was not installed by this tool, so it is left alone. Remove it by hand if you are sure."
    }
    if (-not (Test-Writable $LangDir.FullName)) {
        Stop-WithError "No write access to $($LangDir.FullName). Run Install-DungeonMaps.bat as administrator."
    }
    Remove-Item $PatchPath -Force
    Remove-Item $StateFile -Force -ErrorAction SilentlyContinue
    Say "Removed $PatchName. Start the game again to unload the $Title." Green
}

switch ($Action) {
    "Install" { Install-Patch }
    "Update"  { Install-Patch -UpdateOnly }
    "Remove"  { Remove-Patch }
    "Status"  { Show-Status }
    "Menu" {
        while ($true) {
            Clear-Host
            Say "Carbonite - map patches for the 3.3.5a client (WDM patch by Trimitor)" Cyan
            Show-Status
            Say "  Dungeon maps (Classic and TBC instances):"
            Say "    1  Install    2  Update    3  Remove"
            Say "  Cave, mine and starting area maps (beta, needs the dungeon maps):"
            Say "    4  Install    5  Update    6  Remove"
            Say "  Q  Quit"
            $c = Read-Host "Choose"
            switch ($c.ToUpper()) {
                "1" { Set-Patch "M"; Install-Patch; Read-Host "Press Enter" | Out-Null }
                "2" { Set-Patch "M"; Install-Patch -UpdateOnly; Read-Host "Press Enter" | Out-Null }
                "3" { Set-Patch "M"; Remove-Patch; Read-Host "Press Enter" | Out-Null }
                "4" { Set-Patch "N"; Install-Patch; Read-Host "Press Enter" | Out-Null }
                "5" { Set-Patch "N"; Install-Patch -UpdateOnly; Read-Host "Press Enter" | Out-Null }
                "6" { Set-Patch "N"; Remove-Patch; Read-Host "Press Enter" | Out-Null }
                "Q" { exit 0 }
            }
        }
    }
}
