# Privacy policy: Vault Sync

Effective date: 2026-12-20

Contact: https://tanya.engineer/vault-sync/

Vault Sync keeps your data on your own devices. The developer has no server and receives no data.

## What the app reads

Each source is off until you switch it on. The app asks for permission only then.

- Apple Health: body weight, when weight sync or the Health summary is on. Steps, sleep, resting heart rate and heart rate variability, when the Health summary is on.
- Calendar: the events of a day, when you switch Calendar on. Event titles only if you also switch on titles.
- Reminders: reminders due or completed on a day, when you switch Reminders on.
- Camera: only to scan the pairing code of your Mac. No picture is kept.
- Your notes: the daily notes (`YYYY-MM-DD.md`) in the folder you pick.

## What the app writes

- Apple Health: body weight only, when weight sync is on and a note holds a weight. You see each change before it is applied. A change by the Shortcuts action is applied only when it is clear, and only after you approved a first weight change in the app.
- Your notes: the weight property and one marked section of a daily note, inside the folder you pick. Nothing else in a note is changed.
- If the folder is in iCloud Drive, nothing is copied from Health to notes. Calendar events and reminders are still written into notes in any folder you pick, including an iCloud folder.

## What stays on the iPhone

- Settings, a bookmark to your folder, and the last synced weight per day. They are stored in the app container with complete file protection and are not backed up.
- The pairing secret for your Mac, if you use the Mac link. It is kept in the iPhone keychain, on this device only. It is never sent over the network. The Mac keeps a key derived from it, in a file only your Mac user can read.
- Demo mode: sample notes and a state file in the app container. "Reset demo" removes them. Demo mode does not use your folder, Health or your Mac.
- The app writes no logs of health values, titles or paths.

## Mac link (optional)

It is off until you pair a Mac. It copies whole files of the folder you chose between this iPhone and your own Mac, in both directions, over your local network or your own VPN. The connection uses TLS 1.3 and a pinned certificate of your Mac. Replaced or removed files go to a trash folder on the receiving device for 30 days. It needs the companion tool `vault-link`, running on your own Mac. Nothing goes to any other computer.

## Sharing, advertising and tracking

- The developer collects nothing: no account, no analytics, no crash reports, no identifiers.
- Nothing is used for advertising or tracking.
- Nothing is shared with third parties. The app has no third-party code.
- Apple Health, Calendar and Reminders data are not stored in iCloud by this app.

## Not medical

Vault Sync is not a medical device. It gives no medical advice. Do not use it to decide on treatment.

## Your choices

- Switch any source off in the app, or revoke access in iOS Settings or in the Health app.
- Delete the app to remove its stored settings. Notes in your folder and entries in Health stay where they are.
- Use "Remove this pairing" and "Forget this link" in the Mac link screen to stop the link. No file is removed.

## Changes

If this policy changes in a way that matters, the app asks for your agreement again.
