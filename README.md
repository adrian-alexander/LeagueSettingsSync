# League Config Transfer

Copy your League of Legends settings (keybindings, graphics, rune pages) from one account to another.

## How It Works

The script connects to the League Client's local API (LCU) while it's running and reads/writes settings directly. This ensures they sync to Riot's servers and persist across logins.

## What Gets Transferred

- **Graphics & gameplay** — resolution, HUD scale, minimap size, etc.
- **Keybindings** — spells, items, camera, quick cast, etc.
- **Rune pages** — all custom rune pages
- **Item sets** — custom item builds

## Setup

Allow PowerShell scripts to run (one-time):

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

## Usage

### Export settings from your main account

1. Log into your **main** account and launch League
2. Wait until you see the home/lobby screen
3. Run:

```powershell
.\league-config.ps1 export MySettings
```

### Import settings into another account

1. Log out, log into your **alt** account and launch League
2. Wait until you see the home/lobby screen
3. Run:

```powershell
.\league-config.ps1 import MySettings
```

### List saved profiles

```powershell
.\league-config.ps1 list
```

## Notes

- The League client **must be open** when you run the script.
- You can save multiple profiles with different names (e.g. `MainSettings`, `ARAMSetup`).
- Profiles are saved in the `profiles/` folder next to the script.
- If League is installed somewhere other than `C:\Riot Games\League of Legends`, edit the `$LeagueInstallPath` variable at the top of the script.


Working as of Patch 26.7