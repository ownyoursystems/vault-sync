# Vault Sync for iOS

Type your weight in today's note and it appears in Apple Health.
Steps, sleep, calendar and reminders go the other way, into your Markdown daily notes.

Free, open source, and local: no cloud, no account, no analytics. The only connection is an optional one to your own Mac.

<p>
  <img src="docs/assets/02-main.jpg" alt="Main screen" width="230">
  <img src="docs/assets/03-preview-changes.jpg" alt="Preview of changes in demo mode" width="230">
  <img src="docs/assets/04-mac-link.jpg" alt="Link to your own Mac" width="230">
</p>

**Documentation: [ownyoursystems.github.io/vault-sync](https://ownyoursystems.github.io/vault-sync/)**

## What it does

- Reads and writes `YYYY-MM-DD.md` notes in a folder you choose (Obsidian or any Markdown app).
- Syncs the `weight` property with Apple Health in both directions.
- Adds a marked section with steps, sleep, resting heart rate, HRV, calendar events and reminders.
- Shows every change before writing it.
- Optional: keeps the folder equal on your iPhone and your own Mac, paired by QR code.
- Two Shortcuts actions run a sync without opening the app.

This is an iPhone app. There is no Mac app: the Mac side of the link is `vault-link`, a command line tool in this repository.

It is made for a notes folder stored on the iPhone itself, not in iCloud Drive. Why: [Apple limits](docs/limits.md).

## Status

Early development. Not in the App Store yet; the planned store name is "Vault Data Sync".

Pairing by QR code and a sync with a Mac have run between a real iPhone and a Mac. Not tested on a real iPhone: Health, calendar and reminders, a vault open in Obsidian, conflicts and deletions, the Shortcuts actions. There was no independent audit. Try it on a copy of your notes first and keep a backup.

## Try it

```sh
(cd Core && swift test)
xcodegen generate
open VaultSync.xcodeproj
```

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen). "Try with sample notes" in the app shows the full flow without Health data, a notes folder or a Mac.

## Read more

| Page | What is in it |
|---|---|
| [Setup](docs/setup.md) | First run, permissions, Shortcuts, the Mac side and how to keep it running |
| [How it works](docs/SPEC.md) | Rules for notes and weight, file safety |
| [Mac link](docs/LINK.md) | The channel, sync rules, safety rules and limits |
| [Apple limits](docs/limits.md) | What iOS, HealthKit and iCloud do not allow |
| [Development](docs/development.md) | Tests, layout and rules for a change |
| [Privacy policy](docs/PRIVACY.md) | What the app reads and where it goes |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems as described in [SECURITY.md](SECURITY.md).

Written with AI assistance (Claude Code).

## License

Apache-2.0
