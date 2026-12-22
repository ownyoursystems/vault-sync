# Contributing

Small pull requests are welcome. For a new feature, open an issue first.

## Rules

1. No networking outside `Core/Sources/VaultLink`, no analytics or third-party dependencies.
2. Never use real health data, calendars or notes in code, tests, issues or screenshots.
3. A change to note editing or sync rules needs a test in `Core/Tests`.
4. When a case is unclear, report it to the user. Do not guess.

Before a pull request, run `(cd Core && swift test)` and `./check-local-only.sh`.

## Good first tasks

- Custom daily note name formats.
- Height, body fat or waist as more two-way values.
- VoiceOver and Dynamic Type review.
- Translations.
- Tests with real calendar and reminder entries in the Simulator.
