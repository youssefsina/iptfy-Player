# Packaging, installing and updating (personal use)

## Build the packages

```bash
./scripts/fetch-vlckit.sh            # once per clone
echo "TEAM_ID=<team id>" > Config/Signing.local   # once; git-ignored
./scripts/package.sh                 # ≈ 3–5 min, no windows
```

`package.sh` makes a clean Release build signed with your Apple Development identity. Then it
checks the build and writes:

| File | What |
|---|---|
| `dist/iptfy Player.app` | the app |
| `dist/iptfy Player-<version>.dmg` | installer window: app + Applications shortcut (signed, compressed) |
| `dist/iptfy Player-<version>.zip` | the app zipped with `ditto` (keeps signatures) |
| `dist/SHA256SUMS-<version>.txt` | checksums |

What it checks (it stops at the first failure):
- **Signatures:** `codesign --deep --strict` passes, and every Mach-O file is signed by your team.
- **Hardened Runtime:** on for the app and VLCKit.
- **Entitlements:** exactly the four expected ones (App Sandbox, network client, user-selected
  read-only files, app-scope bookmarks), and no `get-task-allow`, so the build can't be debugged.
- **Contents:** an arm64 slice exists. There are no test bundles, dSYMs, home-folder paths,
  sample streams or showcase data.
- **Independent launch:** a hidden launch (`--launch-probe`) from a copy outside the project.
- **DMG:** the image verifies, and the app inside it keeps a valid signature.

`dist/` is git-ignored.

The DMG window layout is a template in `scripts/dmg/` (background drawn by `background.swift`,
Finder layout in `DS_Store`). To change it, edit those files and run
`./scripts/package.sh --design-dmg`. That shows a Finder window for a few seconds and saves the
new layout.

## Install

Open `iptfy Player-<version>.dmg` and drag **iptfy Player** onto **Applications**. Or copy
`dist/iptfy Player.app` to `/Applications`. The app doesn't need Xcode, Terminal or the project
folder.

## Update without losing anything

1. Change the version: `MARKETING_VERSION` in the project, plus `CURRENT_PROJECT_VERSION` for
   each build.
2. Run `./scripts/package.sh`.
3. Quit iptfy Player, then replace `/Applications/iptfy Player.app` with the new one (drag from
   the DMG and choose Replace).

Your data is not inside the app, so replacing it keeps everything:
- **Library, favorites, history and resume points:**
  `~/Library/Containers/dev.streamly.Streamly/` (SwiftData store, settings, caches).
- **Credentials and playlist links:** in the login Keychain (service `dev.streamly.Streamly`).
  macOS lets the app read them without asking, as long as it has:
  - the same bundle identifier (`dev.streamly.Streamly`);
  - an Apple Development certificate with the same name from the same team.

  A renewed certificate meets both. Never change the bundle identifier.
- **Database:** schema migrations (`StreamlyMigrationPlan`) upgrade the store on first launch.

To check an installed copy without opening a window:

```bash
"/Applications/iptfy Player.app/Contents/MacOS/iptfy Player" --launch-probe
STREAMLY_PROVIDER_CHECK_OFFLINE=1 "/Applications/iptfy Player.app/Contents/MacOS/iptfy Player" --provider-check
```

The second command counts the library and confirms the Keychain item is readable. It doesn't
print secrets or use the network.

## Limitations of local signing

- **Not notarized.** Notarization needs a paid Developer ID, which isn't used here.
  - `spctl --assess` reports "rejected". This is expected: only notarized Developer ID apps pass
    it.
  - Apps you build or copy locally carry no quarantine flag, so they open normally on this Mac.
  - A copy that arrives through a browser, mail or AirDrop is quarantined, and Gatekeeper blocks
    it. To open it: System Settings ▸ Privacy & Security ▸ Open Anyway.
  - The package is meant for this Mac. Other Macs need that override, and on them it works only
    if they trust the same certificate.
- **The Apple Development certificate expires on 2027-12-12.** Before then, renew it in
  Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates. Then rebuild and reinstall; the Keychain
  access is kept (see above).
- **Signing needs Apple's WWDR G3 intermediate certificate.** If
  `security find-identity -v -p codesigning` shows 0 valid identities, install it from
  apple.com/certificateauthority.
- **Universal app.** The build is arm64 plus x86_64, because VLCKit ships both slices.
- **Self-test switch names remain as strings in Release, but are inert.** The switches only read
  their arguments in Debug builds. Release keeps two hidden, read-only maintenance switches:
  `--launch-probe` and `--provider-check`.
- **Real-provider playback hasn't been verified for 1.0.0.** The demo account expired on
  2026-12-14 (provider-reported). Local data and Keychain access were verified with the packaged
  app.
