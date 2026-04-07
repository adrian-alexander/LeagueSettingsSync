<#
.SYNOPSIS
    Export and import League of Legends settings between accounts.

.DESCRIPTION
    This script connects to the running League Client's local API (LCU API)
    to export and import settings. Unlike copying config files, this approach
    pushes settings directly through the client so they properly sync to
    Riot's servers and persist across logins.

    What gets transferred:
      - Game settings    : resolution, graphics quality, HUD scale, etc.
      - Input settings   : keybindings, mouse sensitivity, quick cast, etc.
      - Rune pages       : all custom rune pages (default pages are skipped)
      - Item sets        : custom item set builds (if any)

    How it works:
      The League Client exposes a local REST API on localhost while running.
      Connection details (port & auth token) are read from a "lockfile" that
      League creates on launch. The script authenticates and uses the API to
      read/write settings, which the client then syncs to the server.

.EXAMPLE
    # Step 1: Log into your MAIN account and launch League of Legends.
    #         Wait until you reach the lobby/home screen.
    .\league-config.ps1 export MySettings

    # Step 2: Log out. Log into your ALT account and launch League.
    #         Wait until you reach the lobby/home screen.
    .\league-config.ps1 import MySettings

    # To see what profiles you've saved:
    .\league-config.ps1 list

.NOTES
    - The League client MUST be open and on the home/lobby screen.
    - You do NOT need to close the client to run this script.
    - Settings are saved to a "profiles" folder next to this script.
    - You can have multiple named profiles (e.g. "MainSettings", "ARAMSetup").
#>

param(
    [Parameter(Position = 0)]
    [ValidateSet("export", "import", "list")]
    [string]$Action,

    [Parameter(Position = 1)]
    [string]$ProfileName
)

# Path to League install - change this if your League is installed elsewhere
$LeagueInstallPath = "C:\Riot Games\League of Legends"

# Profiles are saved in a "profiles" subfolder next to this script
$ProfilesDir = Join-Path $PSScriptRoot "profiles"

# ============================================================================
# LCU CONNECTION
# The League Client Update (LCU) runs a local web server while the client is
# open. We read connection info from a "lockfile" to authenticate with it.
# ============================================================================

function Get-LCUConnection {
    $lockfilePath = Join-Path $LeagueInstallPath "lockfile"
    if (-not (Test-Path $lockfilePath)) {
        Write-Host "ERROR: League client is not running." -ForegroundColor Red
        Write-Host "Launch League of Legends first, then run this script." -ForegroundColor Yellow
        exit 1
    }

    # The lockfile is a colon-separated string with this format:
    #   LeagueClient:{process_id}:{port}:{auth_password}:{protocol}
    # Example: LeagueClient:12345:54321:abc123xyz:https
    #
    # We use FileShare.ReadWrite because League holds a lock on this file
    $stream = [System.IO.File]::Open($lockfilePath, 'Open', 'Read', 'ReadWrite')
    $reader = New-Object System.IO.StreamReader($stream)
    $lockContent = $reader.ReadToEnd()
    $reader.Close()
    $stream.Close()

    $parts = $lockContent.Split(':')
    if ($parts.Count -lt 5) {
        Write-Host "ERROR: Could not parse lockfile." -ForegroundColor Red
        exit 1
    }

    $port = $parts[2]
    $password = $parts[3]
    $protocol = $parts[4]

    # LCU uses Basic auth with username "riot" and the password from the lockfile
    $base64Auth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("riot:$password"))

    return @{
        BaseUrl = "${protocol}://127.0.0.1:${port}"
        Headers = @{ "Authorization" = "Basic $base64Auth" }
    }
}

# Helper to make HTTP requests to the LCU API.
# Usage: Invoke-LCU $conn "GET" "/lol-perks/v1/pages"
#        Invoke-LCU $conn "PATCH" "/lol-game-settings/v1/game-settings" $settingsObject
function Invoke-LCU {
    param(
        [hashtable]$Connection,  # Connection info from Get-LCUConnection
        [string]$Method,         # HTTP method: GET, POST, PATCH, PUT, DELETE
        [string]$Endpoint,       # API endpoint path, e.g. "/lol-perks/v1/pages"
        [object]$Body            # Optional request body (will be converted to JSON)
    )

    $url = "$($Connection.BaseUrl)$Endpoint"
    $params = @{
        Uri = $url
        Method = $Method
        Headers = $Connection.Headers
        ContentType = "application/json"
    }

    # The LCU uses a self-signed HTTPS certificate on localhost.
    # We need to bypass certificate validation or requests will fail.
    if (-not ([System.Management.Automation.PSTypeName]'TrustAllCertsPolicy').Type) {
        Add-Type @"
using System.Net;
using System.Security.Cryptography.X509Certificates;
public class TrustAllCertsPolicy : ICertificatePolicy {
    public bool CheckValidationResult(ServicePoint sp, X509Certificate cert,
        WebRequest req, int problem) { return true; }
}
"@
    }
    [System.Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCertsPolicy
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

    if ($Body) {
        $jsonBody = $Body | ConvertTo-Json -Depth 20 -Compress
        $params.Body = $jsonBody
    }

    try {
        $response = Invoke-RestMethod @params
        return $response
    } catch {
        $status = $_.Exception.Response.StatusCode.value__
        Write-Host "  LCU API error ($Method $Endpoint): $status - $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
}

# ============================================================================
# USAGE / HELP
# ============================================================================

function Show-Usage {
    Write-Host ""
    Write-Host "League Config Transfer Tool (LCU API)" -ForegroundColor Cyan
    Write-Host "======================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Usage:" -ForegroundColor Yellow
    Write-Host "  .\league-config.ps1 export <ProfileName>  - Save current account's config"
    Write-Host "  .\league-config.ps1 import <ProfileName>  - Load config into current account"
    Write-Host "  .\league-config.ps1 list                  - List saved profiles"
    Write-Host ""
    Write-Host "The League client MUST be open (home/lobby screen)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Workflow:" -ForegroundColor Yellow
    Write-Host "  1. Log into your MAIN account and launch League" -ForegroundColor White
    Write-Host "     (wait until you see the home/lobby screen)" -ForegroundColor DarkGray
    Write-Host "  2. Run: .\league-config.ps1 export MySettings"
    Write-Host "  3. Log out, log into your ALT account and launch League" -ForegroundColor White
    Write-Host "     (wait until you see the home/lobby screen)" -ForegroundColor DarkGray
    Write-Host "  4. Run: .\league-config.ps1 import MySettings"
    Write-Host "  5. Done! Your alt now has the same settings." -ForegroundColor White
    Write-Host ""
    Write-Host "What gets transferred:" -ForegroundColor Yellow
    Write-Host "  - Graphics & gameplay settings (resolution, HUD scale, etc.)"
    Write-Host "  - Keybindings (spells, items, camera, quick cast, etc.)"
    Write-Host "  - Rune pages (all custom pages)"
    Write-Host "  - Item sets (custom builds)"
    Write-Host ""
}

# ============================================================================
# EXPORT
# Reads settings from the running League client and saves them to a named
# profile folder under ./profiles/<ProfileName>/
# ============================================================================

function Export-Config {
    param([string]$Name)

    $conn = Get-LCUConnection
    Write-Host "Connected to League client." -ForegroundColor Green

    $profilePath = Join-Path $ProfilesDir $Name
    if (Test-Path $profilePath) {
        $confirm = Read-Host "Profile '$Name' already exists. Overwrite? (y/N)"
        if ($confirm -ne 'y') {
            Write-Host "Aborted." -ForegroundColor Red
            return
        }
        Remove-Item $profilePath -Recurse -Force
    }
    New-Item -ItemType Directory -Path $profilePath -Force | Out-Null

    $exported = 0

    # 1. Game settings (graphics, gameplay)
    $gameSettings = Invoke-LCU $conn "GET" "/lol-game-settings/v1/game-settings"
    if ($gameSettings) {
        $gameSettings | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $profilePath "game-settings.json")
        Write-Host "  [OK] Game settings (graphics, gameplay)" -ForegroundColor Green
        $exported++
    }

    # 2. Input settings (keybindings)
    $inputSettings = Invoke-LCU $conn "GET" "/lol-game-settings/v1/input-settings"
    if ($inputSettings) {
        $inputSettings | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $profilePath "input-settings.json")
        Write-Host "  [OK] Input settings (keybindings)" -ForegroundColor Green
        $exported++
    }

    # 3. Rune pages
    #    The API returns both default (preset) and custom pages.
    #    We only save custom ones (isDeletable=true) since defaults exist on every account.
    $runePages = Invoke-LCU $conn "GET" "/lol-perks/v1/pages"
    if ($runePages) {
        $customPages = @($runePages | Where-Object { $_.isDeletable -eq $true })
        $customPages | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $profilePath "rune-pages.json")
        Write-Host "  [OK] Rune pages ($($customPages.Count) custom pages)" -ForegroundColor Green
        $exported++
    }

    # 4. Which rune page is currently selected (so we can restore the selection)
    $currentPage = Invoke-LCU $conn "GET" "/lol-perks/v1/currentpage"
    if ($currentPage) {
        $currentPage | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $profilePath "current-rune-page.json")
        $exported++
    }

    # 5. Item sets
    $itemSets = Invoke-LCU $conn "GET" "/lol-item-sets/v1/item-sets"
    if ($itemSets) {
        $itemSets | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $profilePath "item-sets.json")
        Write-Host "  [OK] Item sets" -ForegroundColor Green
        $exported++
    }

    # Save metadata
    @{
        ExportedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        ItemsExported = $exported
    } | ConvertTo-Json | Set-Content (Join-Path $profilePath "_metadata.json")

    Write-Host ""
    Write-Host "Exported $exported setting group(s) to profile '$Name'" -ForegroundColor Cyan
}

# ============================================================================
# IMPORT
# Reads a saved profile and pushes settings into the running League client.
# The client then syncs these to the server, so they persist across logins.
# ============================================================================

function Import-Config {
    param([string]$Name)

    $profilePath = Join-Path $ProfilesDir $Name
    if (-not (Test-Path $profilePath)) {
        Write-Host "ERROR: Profile '$Name' not found." -ForegroundColor Red
        Write-Host "Run '.\league-config.ps1 list' to see available profiles." -ForegroundColor Yellow
        return
    }

    $conn = Get-LCUConnection
    Write-Host "Connected to League client." -ForegroundColor Green

    $imported = 0

    # 1. Game settings
    $gameSettingsFile = Join-Path $profilePath "game-settings.json"
    if (Test-Path $gameSettingsFile) {
        $gameSettings = Get-Content $gameSettingsFile -Raw | ConvertFrom-Json
        $result = Invoke-LCU $conn "PATCH" "/lol-game-settings/v1/game-settings" $gameSettings
        if ($result -ne $null) {
            Write-Host "  [OK] Game settings (graphics, gameplay)" -ForegroundColor Green
            $imported++
        }
    }

    # 2. Input settings
    $inputSettingsFile = Join-Path $profilePath "input-settings.json"
    if (Test-Path $inputSettingsFile) {
        $inputSettings = Get-Content $inputSettingsFile -Raw | ConvertFrom-Json
        $result = Invoke-LCU $conn "PATCH" "/lol-game-settings/v1/input-settings" $inputSettings
        if ($result -ne $null) {
            Write-Host "  [OK] Input settings (keybindings)" -ForegroundColor Green
            $imported++
        }
    }

    # 3. Tell the client to persist game/input settings to Riot's servers.
    #    Without this call, settings would only apply locally and get overwritten on next login.
    $saveResult = Invoke-LCU $conn "POST" "/lol-game-settings/v1/save"
    if ($saveResult) {
        Write-Host "  [OK] Settings saved to server" -ForegroundColor Green
    }

    # 4. Rune pages
    #    Rune pages can't be "updated" via API — we have to delete the alt's
    #    existing custom pages and recreate them from the saved profile.
    $runePagesFile = Join-Path $profilePath "rune-pages.json"
    if (Test-Path $runePagesFile) {
        $importPages = Get-Content $runePagesFile -Raw | ConvertFrom-Json

        # Delete the alt account's existing custom rune pages first
        $existingPages = Invoke-LCU $conn "GET" "/lol-perks/v1/pages"
        if ($existingPages) {
            $customExisting = @($existingPages | Where-Object { $_.isDeletable -eq $true })
            foreach ($page in $customExisting) {
                Invoke-LCU $conn "DELETE" "/lol-perks/v1/pages/$($page.id)" | Out-Null
            }
            if ($customExisting.Count -gt 0) {
                Write-Host "  [OK] Deleted $($customExisting.Count) existing rune pages" -ForegroundColor DarkGray
            }
        }

        # Recreate rune pages from the saved profile
        # We only send the essential fields — the API assigns new IDs automatically
        $createdCount = 0
        foreach ($page in $importPages) {
            $newPage = @{
                name = $page.name
                primaryStyleId = $page.primaryStyleId
                subStyleId = $page.subStyleId
                selectedPerkIds = $page.selectedPerkIds
                current = $page.current
            }
            $result = Invoke-LCU $conn "POST" "/lol-perks/v1/pages" $newPage
            if ($result) { $createdCount++ }
        }
        Write-Host "  [OK] Rune pages ($createdCount created)" -ForegroundColor Green
        $imported++
    }

    # 5. Item sets
    #    Item sets are tied to an account ID, so we need to look up the current
    #    account and swap the ID before pushing the saved item sets.
    $itemSetsFile = Join-Path $profilePath "item-sets.json"
    if (Test-Path $itemSetsFile) {
        $itemSets = Get-Content $itemSetsFile -Raw | ConvertFrom-Json
        $currentPlayer = Invoke-LCU $conn "GET" "/lol-summoner/v1/current-summoner"
        if ($currentPlayer -and $itemSets) {
            $itemSets.accountId = $currentPlayer.accountId
            $result = Invoke-LCU $conn "PUT" "/lol-item-sets/v1/item-sets" $itemSets
            if ($result -ne $null) {
                Write-Host "  [OK] Item sets" -ForegroundColor Green
                $imported++
            }
        }
    }

    Write-Host ""
    Write-Host "Imported $imported setting group(s) from profile '$Name'" -ForegroundColor Cyan
    Write-Host "Settings are now synced to the server for this account." -ForegroundColor Green
}

# ============================================================================
# LIST PROFILES
# ============================================================================

function Show-Profiles {
    if (-not (Test-Path $ProfilesDir)) {
        Write-Host "No profiles saved yet." -ForegroundColor Yellow
        return
    }

    $profiles = Get-ChildItem $ProfilesDir -Directory | Where-Object { $_.Name -notlike "_backup_*" }
    if ($profiles.Count -eq 0) {
        Write-Host "No profiles saved yet." -ForegroundColor Yellow
        return
    }

    Write-Host ""
    Write-Host "Saved Profiles:" -ForegroundColor Cyan
    Write-Host "---------------" -ForegroundColor Cyan
    foreach ($p in $profiles) {
        $metaFile = Join-Path $p.FullName "_metadata.json"
        $info = ""
        if (Test-Path $metaFile) {
            $meta = Get-Content $metaFile | ConvertFrom-Json
            $info = " (exported $($meta.ExportedAt))"
        }
        Write-Host "  $($p.Name)$info" -ForegroundColor White
    }
    Write-Host ""
}

# ============================================================================
# MAIN - Parse arguments and run the appropriate action
# ============================================================================

if (-not $Action) {
    Show-Usage
    exit 0
}

if ($Action -eq "list") {
    Show-Profiles
    exit 0
}

if (-not $ProfileName) {
    Write-Host "ERROR: Profile name required." -ForegroundColor Red
    Write-Host "Usage: .\league-config.ps1 $Action <ProfileName>" -ForegroundColor Yellow
    exit 1
}

# Reject invalid characters that would break folder creation
if ($ProfileName -match '[\\/:*?"<>|]') {
    Write-Host "ERROR: Profile name contains invalid characters." -ForegroundColor Red
    exit 1
}

switch ($Action) {
    "export" { Export-Config -Name $ProfileName }
    "import" { Import-Config -Name $ProfileName }
}
