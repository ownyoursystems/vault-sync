# Vault Sync for iOS: specification v0.1

Working title. A separate, free and open-source iPhone app. It moves data between
Apple Health, Calendar, Reminders and the daily notes of a Markdown vault (Obsidian).
Everything happens on the phone. All examples use synthetic data.

## Why

- Several apps export Apple Health to Markdown. They are export-only, or need the
  user's own server to write back to Health.
- The gap: type a weight in today's note and it appears in Apple Health, with no server.

## Principles

1. Local only. The Health sync part has no networking code. Only the optional Mac link (`Core/Sources/VaultLink`) uses the network. The app has no account, analytics or third-party dependency.
2. Never lose user text. Only one frontmatter key and our own marked section may change.
3. Never guess. An unclear case becomes a conflict that the user resolves.
4. Never delete health data or notes.
5. Preview before writing. Automatic runs apply only unambiguous changes.

## v0.1 features

| Feature | Detail |
|---|---|
| Vault | User picks the daily notes folder; access is kept as a bookmark. Notes are found as `YYYY-MM-DD.md`, also in subfolders |
| Health to note | Steps, sleep, resting heart rate, HRV and weight in a marked section |
| Calendar to note | Events of the day; optional "busy" mode without titles |
| Reminders to note | Due or completed that day, as tasks |
| Note to Health | `weight` in frontmatter becomes a body mass sample |
| Health to frontmatter | A weight in Health fills an empty or missing `weight` key |
| Backfill | Last 1, 7, 30 or 90 days, existing notes only |
| Preview | Every planned change is listed before it is applied |
| Shortcuts | One "Sync" action, so a personal automation can run it when Obsidian is closed |

Each source is off until switched on. Permission is requested only then.

Not in v0.1: contacts, servers, webhooks, Git, Google Sheets, cloud services, medications,
mood, cycle data, workouts, background refresh, creating notes.

## Marked section

    %% vault-sync:start %%
    ...
    %% vault-sync:end %%

- Missing markers: append the section at the end of the note.
- Exactly one ordered pair: replace only the text between the markers.
- Any other count or order: conflict, the file is not touched.
- Text from calendars and reminders is untrusted: newlines are collapsed, and marker text,
  wikilinks, embeds, HTML and inline code characters are neutralised.

## Weight: three-way comparison

State per day: last synced value (`base`). N = note value, H = latest Health sample that day.

| Note | Health | Base | Result |
|---|---|---|---|
| N | none | none | write to Health |
| none | H | none | write to note |
| N = H | same | any | no change, record base |
| N differs from H | H | none | conflict |
| changed | = base | base | write to Health if our own sample, otherwise conflict |
| = base | changed | base | write to note |
| changed | changed | base | conflict |
| removed on one side | = base | base | conflict; never delete, never refill silently |
| none | none | base | forget the base; a later value is new |

- Equal means within 0.05 kg. Units kg or lb, chosen by the user. `70.5` and `70,5` are accepted.
- Anything else in the key, a duplicate key, a value outside 20 to 400 kg, or a future date: reported, not written.
- A written sample is marked as user-entered, timed at 12:00 local (or now, if earlier today),
  with a sync identifier and version, so a correction replaces our own sample.
- HealthKit does not reveal denied read access: it looks like "no data". The app says so,
  and the first note-to-Health write always needs manual approval.
- Since iOS 27 a person can share only recent data. Days before that limit are skipped, not treated as empty.
- Health and the note are read again right before writing. If either changed since the preview, the day is skipped.

## File safety

- Coordinated reads and writes. The file is re-read before writing; if it changed since the preview, skip it.
- A note not downloaded from iCloud is "unavailable", never "empty".
- Bytes outside the edited region stay identical, including CRLF and a missing final newline.
- Non-UTF-8 files and symbolic links are skipped.

## Privacy

- Sync state is stored with complete file protection and excluded from backup.
- No health value, title or path is logged.
- Apple guideline 5.1.3 forbids storing personal health information in iCloud. In an iCloud folder nothing
  is copied from Health to notes; weight from a note can still be saved to Health. Calendar events and reminders are still written into notes in any chosen folder. A developer can lift this
  for a personal build with the `ALLOW_HEALTH_IN_ICLOUD` compilation flag. It must never be set in a release.
- Other synced folders (for example Dropbox) are not detected.
- `check-local-only.sh` is a pattern search that a person runs. It reports networking APIs outside the Mac link, web code and dependencies. It is not wired into the build or CI.

## Architecture

- `Core/`: Swift package. `VaultSyncCore` (note editing, planning, rendering) uses Foundation only. `VaultLink` (the Mac link) uses Network, CryptoKit and Security. Unit tested.
- `App/`: SwiftUI, HealthKit, EventKit, folder access, App Intent. iOS 26 and later.
