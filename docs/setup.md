# Setup

## What you need

- An iPhone with iOS 26 or later.
- A folder of daily notes named `YYYY-MM-DD.md`, stored on the iPhone itself. Notes in subfolders are found too.
- To build from source: a Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen), and an Apple developer team, because HealthKit needs one on a real device.
- For the optional Mac link: a Mac with macOS 26 or later, on the same home network or private VPN as the phone.

A folder in iCloud Drive works only in part. See [Apple limits](limits.md).

## Try it first, with sample notes

1. Open the app, read the first screen and tap "I agree".
2. Tap "Try with sample notes", then "Create sample notes".
3. Tap "Preview changes".

The demo uses sample notes and sample health values. It needs no Apple Health access, no folder and no Mac. "Reset demo" removes the sample notes again.

## Build the app

```sh
(cd Core && swift test)
./check-local-only.sh
xcodegen generate
open VaultSync.xcodeproj
```

For a real iPhone, put your own `APP_BUNDLE_ID` and `DEVELOPMENT_TEAM` in `Local.xcconfig`. Git ignores this file.

## First run with your own notes

Work on a copy of your notes the first time, and keep a backup.

1. Tap "Choose daily notes folder" and pick the folder. The app keeps access to this folder only.
2. Under "Copy to the note", switch on what you want: "Health summary", "Calendar", "Reminders". iOS asks for permission at that moment, not before.
3. To sync weight, switch on "Sync weight both ways" and choose the unit. Allow both reading and writing of weight. If reading is refused, Health looks empty to the app.
4. Choose how many days back: the last 1, 7, 30 or 90. Only notes that already exist are used. The app creates no notes.
5. Tap "Preview changes". Read the list.
6. Tap "Apply". A day whose note or Health entry changed since the preview is skipped.

### What a note looks like

The weight is a property in the frontmatter:

```markdown
---
weight: 70.5
---
```

The day summary goes between two markers. Text outside the markers is not touched:

```markdown
%% vault-sync:start %%
### Health
- Weight: 70.5 kg
- Steps: 8240
- Sleep: 7 h 12 min
%% vault-sync:end %%
```

The values above are examples.

## Shortcuts

The app offers two actions in the Shortcuts app. "Sync Daily Notes" runs only after you switch on "Allow the Shortcuts action" in the app.

| Action | What it does |
|---|---|
| Sync Daily Notes | Applies the clear changes between Apple Health, Calendar, Reminders and the notes. Conflicts wait for the app. |
| Sync with Mac | Runs the Mac link for every linked vault. Removals that need confirmation are held for the app. |

Both work from a personal automation, for example at a time of day or when an app closes. The phone must be unlocked.

## Link to your own Mac (optional)

The link copies whole files of one folder between the iPhone and the Mac, in both directions. Read the rules in [Mac link](LINK.md) before you use it with real notes.

### On the Mac

```sh
(cd Core && swift build -c release --product vault-link)
Core/.build/release/vault-link add notes ~/path/to/vault
Core/.build/release/vault-link pair my-iphone
Core/.build/release/vault-link serve
```

- `add` shares one folder under a name. A folder inside iCloud Drive is refused.
- `pair` shows a code. The code is a secret: it holds the pairing secret for that phone.
- `serve` runs until stopped and listens on port 47321 on all addresses. `serve --bind <address>` listens on one address only, for example the VPN address of the Mac. Pair with `pair <phone-name> --host <the same address>` in that case.
- The macOS firewall blocks incoming connections to an unsigned tool until you allow it.
- `vault-link status` lists shared folders and paired phones. `vault-link unpair <phone-name>` revokes a phone.

Use the link on a home network or a private VPN only. Do not forward the port to the internet.

### On the iPhone

1. Tap "Sync vaults with your Mac (optional)".
2. Tap "Scan the code" and point the camera at the code on the Mac, or paste the code.
3. Tap "Show vaults on the Mac" and choose a folder on the iPhone for each one.
4. Tap "Sync now". Keep the app open until it ends.

A sync that would remove more than 10 files asks first. Replaced and removed files stay in a trash folder for 30 days.

### Keep `serve` running

So that "Sync with Mac" finds the Mac without a terminal open, run `serve` at login with a LaunchAgent. Save this as `~/Library/LaunchAgents/<your.label>.vault-link.plist`, with absolute paths:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>your.label.vault-link</string>
  <key>ProgramArguments</key>
  <array><string>/absolute/path/to/Core/.build/release/vault-link</string><string>serve</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/Users/you/Library/Logs/vault-link.log</string>
  <key>StandardErrorPath</key><string>/Users/you/Library/Logs/vault-link.log</string>
</dict>
</plist>
```

Load it:

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/<your.label>.vault-link.plist
```

After a rebuild or `vault-link add`, restart it:

```sh
launchctl kickstart -k gui/$(id -u)/your.label.vault-link
```

In fish, write `(id -u)` in place of `$(id -u)`. The firewall prompt appears again after each rebuild of the unsigned tool.

## Remove everything

- In the app: "Forget this link" or "Remove this pairing" for the Mac link, "Reset demo" for the sample notes.
- On the Mac: `vault-link unpair <phone-name>`, then unload the LaunchAgent if you made one.
- Deleting the app removes its sync state. Your notes and your Health entries stay.
