# Development

```sh
(cd Core && swift test)
./check-local-only.sh
xcodegen generate
xcodebuild -project VaultSync.xcodeproj -scheme VaultSync \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=<a simulator you have>' \
  CODE_SIGNING_ALLOWED=NO build
```

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The Swift package needs macOS 26 to build and test.

Layout:

- `Core/Sources/VaultSyncCore/`: note editing, planning of changes and rendering of the marked section. Foundation only, no networking.
- `Core/Sources/VaultLink/`: the direct link between iPhone and Mac. It uses Network, CryptoKit and Security. This is the only place with networking code.
- `Core/Sources/vault-link/`: the command line tool for the Mac.
- `Core/Tests/`: unit tests for both libraries.
- `App/`: the SwiftUI app. HealthKit, EventKit, folder access, the demo mode and the two App Intents are here.
- `docs/`: this site. `zensical build --strict` builds it into `site/`.

## Rules for a change

1. No networking outside `Core/Sources/VaultLink`, no analytics and no third-party dependency. `./check-local-only.sh` is a pattern search that reports them. A person runs it; it is not part of the build or of CI.
2. Never use real health data, calendars or notes in code, tests, issues or screenshots. All values in this repository are synthetic.
3. A change to note editing or to sync rules needs a test in `Core/Tests`.
4. When a case is unclear, report it to the user. Do not guess.
5. `ALLOW_HEALTH_IN_ICLOUD` is a compilation flag for a personal build. It must never be set in a release.

Small pull requests are welcome. For a new feature, open an issue first. See [CONTRIBUTING.md](https://github.com/ownyoursystems/vault-sync/blob/main/CONTRIBUTING.md).

## Documentation site

```sh
python -m pip install -r requirements-docs.txt
zensical build --strict --clean
```

The site is built on every pull request that touches `docs/` and is published from `main` by `.github/workflows/docs.yml`.
