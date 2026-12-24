---
title: Vault Sync
---

<div class="vs-hero" markdown>
![Vault Sync icon](assets/icon.png)
<div markdown>
# Vault Sync

Apple Health, Calendar and Reminders in your Markdown daily notes. On your iPhone, with no cloud.
</div>
</div>

An iPhone app reads the daily notes of a Markdown folder, for example an Obsidian vault. Type your weight in today's note and it is saved to Apple Health. Steps, sleep, resting heart rate, HRV, the events of the day and reminders go the other way, into a marked section of that day's note.

There is no cloud service, no account, no analytics and no third-party code. The only connection is an optional one to your own Mac, which keeps a notes folder equal on both devices.

[Set up the app](setup.md){ .md-button .md-button--primary }
[Source on GitHub](https://github.com/ownyoursystems/vault-sync){ .md-button }

!!! warning "Early and not audited"
    The unit tests pass and the demo mode works. Pairing by QR code and a sync with a Mac have run between one real iPhone and a Mac, over Wi-Fi and over a private VPN. Not yet tested on a real iPhone: Health, calendar and reminders, a vault that is open in Obsidian, conflicts and deletions, the Shortcuts actions. Nobody independent has reviewed the code. Try it on a copy of your notes first and keep a backup.

<div class="vs-shots" markdown>
![Privacy screen](assets/01-privacy.jpg)
![Main screen](assets/02-main.jpg)
![Preview of changes in demo mode](assets/03-preview-changes.jpg)
![Link to your own Mac](assets/04-mac-link.jpg)
</div>

## How it works

```mermaid
flowchart LR
  subgraph phone [iPhone]
    H[Apple Health] <-- weight --> N[Daily notes folder]
    H -- steps, sleep, heart --> N
    C[Calendar and Reminders, read only] --> N
  end
  subgraph mac [Your Mac, optional]
    M[vault-link] --- F[Notes folder]
  end
  N <-- whole files over pinned TLS 1.3 --> M
```

- Notes are found by name, `YYYY-MM-DD.md`, also in subfolders.
- The app changes two places in a note: the `weight` property and its own marked section. Everything else stays byte for byte.
- Every planned change is listed first. Nothing is written until you apply it.
- An unclear case is reported as a conflict. The app does not guess.

## What you get

<div class="grid cards" markdown>

- **Weight in both directions**

    A weight typed in a note becomes a body mass entry in Apple Health. A weight in Health fills an empty `weight` property. See [How it works](SPEC.md#weight-three-way-comparison).

- **A day summary in the note**

    Steps, sleep, resting heart rate, HRV, calendar events and reminders, in a section between two markers. Each source is off until you switch it on.

- **Preview before writing**

    The list shows every note and every Health entry that would change. Automatic runs apply only changes that are not ambiguous.

- **Optional link to your own Mac**

    A command line tool on the Mac and the app keep a folder equal on both, paired by QR code. No relay and no discovery service. See [Mac link](LINK.md).

- **Shortcuts actions**

    "Sync Daily Notes" and "Sync with Mac" run from a shortcut or a personal automation.

- **Demo mode**

    "Try with sample notes" shows a full run without Apple Health access, a notes folder or a Mac.

</div>

## Where to go next

| Page | What is in it |
|---|---|
| [Setup](setup.md) | Build, first run, permissions, Shortcuts and the Mac link, step by step |
| [How it works](SPEC.md) | Rules for notes and weight, file safety, what is not in this version |
| [Mac link](LINK.md) | The channel, sync rules, safety rules and limits of the direct link |
| [Apple limits](limits.md) | What iOS, HealthKit and iCloud do not allow |
| [Development](development.md) | Tests, layout and rules for changes |
| [Privacy policy](PRIVACY.md) | What the app reads and where it goes |

## App Store

Not in the App Store yet. The planned store name is "Vault Data Sync". Until then the app is built from source, see [Setup](setup.md).

This is an iPhone app. There is no Mac app: the Mac side of the link is `vault-link`, a command line tool in the same repository.

Vault Sync is not a medical device. It gives no medical advice, diagnosis or treatment.

Report a security problem as described in [SECURITY.md](https://github.com/ownyoursystems/vault-sync/blob/main/SECURITY.md).

Licensed under Apache-2.0.
