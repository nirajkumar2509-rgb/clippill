# ClipPill

A small, free clipboard history for your Mac. Copy as many things as you like; nothing you
copied before is lost.

![ClipPill's history window and quick list](docs/screenshot.png)

This is an early project. It has been tested on one Mac with macOS 26, so on macOS 14, macOS 15
and Intel Macs you may be the first to try it. If something breaks, please open an issue.

## What it does

- **Hold ⌘V** to pick from your last 9 copies. Keep ⌘ down, tap V to move, let go to paste. A
  quick ⌘V pastes as usual.
- **⌥V** opens everything you copied, with search, filters, pins and delete.
- **The pill** at the bottom of the screen counts your copies. Click it to see them, or turn it off.
- Keeps text, links and images up to 10 MB each, and the location of files you copy.
- Keeps 500 items by default. You can choose between 50 and 2,000. If saved content passes 1 GB,
  the oldest unpinned copies are removed first.

## Install

1. Download `ClipPill-0.1.0.dmg` from **Releases**, open it, and drag ClipPill to Applications.
2. Open ClipPill. macOS will say it can't check the app, because I don't pay for an Apple
   developer account. If you're fine with that, click **Done** (not Move to Trash), then go to
   **System Settings › Privacy & Security**, scroll down, click **Open Anyway** and
   confirm. You only do this once per version. If you'd rather not, you can build it yourself (below).
3. Follow the short guide. ClipPill asks for **Accessibility** access, which it needs to notice
   hold ⌘V and to paste for you. Without it, ClipPill still saves your copies.

If macOS asks whether ClipPill can paste from other apps, choose **Allow**.

**Updating:** replace the app with the new version. macOS will treat it as a new app, so if
hold ⌘V stops working, remove ClipPill from the Accessibility list and add it again.

## Privacy

- Your copies stay on your Mac, in `~/Library/Application Support/ClipPill`. ClipPill has no
  network code: no account, no tracking, no update check.
- The history is **not encrypted**. Other regular user accounts can't open it, but
  administrators and apps running under your account could. It's left out of Time Machine backups.
- Copies that password managers mark as secret are never saved. Neither are copies made in the
  apps listed in Settings › Privacy.
- Passwords copied from a web page or a browser extension may not be marked as secret, so they
  **can** be saved. Choose Pause Saving in the menu first, or delete them afterwards.
- With Accessibility access ClipPill sees key presses, so it can react to ⌘C, ⌘X and ⌘V. It
  doesn't record what you type.

## Uninstall

1. If you turned on Open at login, turn it off in Settings. Then choose Quit ClipPill in the menu.
2. Move ClipPill from Applications to the Trash.
3. To delete your history too, remove the folder `~/Library/Application Support/ClipPill`.
4. Remove ClipPill from System Settings › Privacy & Security › Accessibility.

## Build it yourself

You need macOS 14 or later and Xcode or its Command Line Tools. So far it has only been built
with Swift 6.3 (Xcode 26).

```bash
./scripts/build-app.sh
open build/ClipPill.app
```

Run the tests with `./scripts/test.sh`. To keep the Accessibility permission between builds, run
`./scripts/make-signing-cert.sh` once first; it adds a signing certificate to your login keychain.
`./scripts/make-dmg.sh` makes the download.

| Folder | What's there |
| --- | --- |
| `Sources/ClipPill/Model` | Items, saving, limits, duplicates |
| `Sources/ClipPill/Clipboard` | Noticing copies, and putting them back |
| `Sources/ClipPill/Input` | Hold ⌘V, ⌥V, finding the text cursor |
| `Sources/ClipPill/UI` | Pill, quick list, history, settings, guide, menu |
| `Sources/ClipPill/App` | Startup, settings, permissions |

## Known limits

- In some apps the quick list opens at the mouse instead of the text cursor.
- A copied file can't be pasted after you move or delete it, unless you turn on Keep copies of
  files in Settings › Capture.
- Updates aren't automatic.

## Licence

[MIT](LICENSE) © 2026 Neeraj Kumar
