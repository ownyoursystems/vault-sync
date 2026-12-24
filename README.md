# Vault Sync for iOS

Working title. Type your weight in today's note and it appears in Apple Health.
Steps, sleep, calendar and reminders go the other way, into your Markdown daily notes.

Free, open source, and local: no cloud, no account, no analytics. The only connection is an optional one to your own Mac.

This is an iPhone app. There is no Mac app: the optional Mac side is `vault-link`, a command line tool in this repository.

It is made for a notes folder that is stored on the iPhone itself, not in iCloud Drive. Apple does not allow apps to store health data in iCloud, so in an iCloud folder the app writes no Health values into notes and the Mac link refuses the folder. Calendar, reminders and saving a weight from a note to Apple Health still work there.

## Status

Early development, v0.1. Tested with synthetic data only.
The direct vault sync with a Mac ([docs/LINK.md](docs/LINK.md)) is unfinished. Pairing by QR code and a small sync work between a real iPhone and a Mac, over Wi-Fi and over a private VPN.
Not tested: a large vault, a vault open in Obsidian, conflicts and deletions on a real iPhone, the Shortcuts action. Health, calendar and reminders were not tested on a real iPhone. There was no independent audit. Because of that, try it on a copy of your notes first and keep a backup. Not in the App Store yet.

## What it does

- Reads and writes `YYYY-MM-DD.md` notes in a folder you choose (Obsidian or any Markdown app).
- Syncs the `weight` property with Apple Health in both directions.
- Adds a marked section with steps, sleep, resting heart rate, HRV, calendar events and reminders.
- Shows every change before writing it.
- Offers a Shortcuts action, so a sync can run when you close Obsidian.

## How it protects your data

- The Health sync changes only the weight property and its own marked section in a note.
- Unclear cases are reported, never guessed. The Health sync deletes no notes and no health entries by other apps.
- The optional Mac link is different: it copies whole files of the chosen folder between the iPhone and your Mac, in both directions, and moves replaced or removed files to a trash folder kept for 30 days. Nothing goes anywhere else. Rules: [docs/LINK.md](docs/LINK.md).
- In iCloud folders nothing is copied from Health to notes, because Apple does not allow it.
- `check-local-only.sh` is a pattern search that a person runs. It reports web code, a dependency, or networking outside the Mac link. It is not part of the build or of CI.

Details and limits: [docs/SPEC.md](docs/SPEC.md).

## App Store status

Not submitted. The planned store name is "Vault Data Sync". A built-in demo mode ("Try with sample notes") lets anyone try the full flow without Health data, a notes folder or a Mac. Privacy policy: [docs/PRIVACY.md](docs/PRIVACY.md).

## Build

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
(cd Core && swift test)
./check-local-only.sh
xcodegen generate
open VaultSync.xcodeproj
```

For a real iPhone, put your own `APP_BUNDLE_ID` and `DEVELOPMENT_TEAM` in `Local.xcconfig` (ignored by Git).

### Mac side of the link (optional)

`vault-link` is a command-line tool in the same package. Build it and share one folder:

```sh
(cd Core && swift build -c release --product vault-link)
Core/.build/release/vault-link add notes ~/path/to/vault
Core/.build/release/vault-link pair my-iphone
Core/.build/release/vault-link serve
```

- `pair` shows a code. Scan it in the app under the Mac link. The code is a secret: it holds the pairing secret for that phone. The secret is never sent over the network; the phone only proves that it knows it.
- `serve` runs until stopped and listens on port 47321 on all addresses. `serve --bind <address>` listens on one address only, for example the Mac's VPN address; pair with `pair <phone-name> --host <the same address>`. The macOS firewall blocks incoming connections to an unsigned tool until you allow it.
- Use it on a home network or a private VPN only. Do not forward the port to the internet.
- A folder inside iCloud Drive is refused.
- `vault-link status` lists shared folders and paired phones; `vault-link unpair <phone-name>` revokes a phone.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems as described in [SECURITY.md](SECURITY.md).

Written with AI assistance (Claude Code).

## License

Apache-2.0
