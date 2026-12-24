# Vault Link: direct sync between iPhone and Mac

Optional and off by default. It keeps a vault folder on the iPhone and one on the Mac equal,
without a cloud. `vault-link` runs on the Mac, the app connects to it.

## Channel

- TLS 1.3 only. The Mac has its own self-signed certificate; the phone accepts exactly that one (SHA-256 pin).
- Each phone has its own random 32-byte pairing secret K. K is never sent. The Mac stores, per phone, a key id and an auth key A = HMAC-SHA256(K, "vault-link auth v2"). The key id is the first 16 bytes of SHA-256(A), in hex.
- A is a secret at rest on the Mac. It is protected by the same file permissions as the Mac identity (0600 file, 0700 folder).
- Handshake, after TLS and the certificate pin check: the phone sends version 2, the key id and a random 32-byte nonce. The Mac answers with its own random 32-byte nonce. The phone sends HMAC-SHA256(A, "vault-link proof v2" + key id + both nonces + the certificate pin). The Mac recomputes it and compares in constant time. Only then is the session authorized. Nonces come from the system random generator and are used once.
- An unknown key id gets a nonce too and fails only at the proof, after a one second delay, so key ids cannot be probed.
- `unpair` revokes a phone. The Mac checks that the key id is still paired before every request, so a running session is closed at its next request.
- Version 1 phones and old pairing codes are refused with a message to pair again. Old pairings on the Mac, which held only a hash, are dropped at load.
- Pairing: the Mac shows a code with addresses, port, pin and K. The code is a secret.
- Works on a home network or a private VPN. No relay, no port forwarding, no discovery service.

## Sync rules

The phone compares three states per file: its copy, the Mac copy, and the last synced copy (base).

| Phone | Mac | Result |
|---|---|---|
| new | none | send |
| none | new | fetch |
| changed | as base | send |
| as base | changed | fetch |
| deleted | as base | move the Mac copy to its trash folder |
| as base | deleted | move the phone copy to its trash folder |
| deleted | changed | the edit wins |
| changed | deleted | the edit wins |
| both changed or both new, different | | keep both: the Mac version keeps the name, the phone version becomes a conflict copy |

## Safety

1. Every replace or removal names the content it expects. If the file differs, nothing happens.
   An edit made during the replacement itself is put back or kept in the trash folder.
2. Nothing is erased directly. Replaced and removed files stay in `.vault-link-trash` for 30 days.
3. More than 10 removals need confirmation. So do two or more that exceed 10 percent of the files, and removing everything.
4. Each folder has a hidden identity file. A missing or different identity stops the sync.
5. Names that differ only by case are reported and skipped, because a Mac cannot hold both.
6. Hidden files are not synced. That includes `.git` and `.obsidian`, so settings stay per device.
7. Symbolic links are skipped and reported as skipped, with everything below a linked folder, so they never cause a removal on the other side. No path may leave the folder. Names with invisible characters (for example U+200B to U+200F, U+2060, U+FEFF, U+00AD) are refused. Files over 100 MB are reported and skipped.
8. A folder inside iCloud Drive is refused, so two sync systems never handle the same files.

## Limits

- iOS does not let an app sync continuously in the background. Sync runs in the app or from the Shortcuts action "Sync with Mac", which works without opening the app, for example from a personal automation. It applies the same rules as the app button and never confirms removals: when confirmation is needed, that vault is held and the dialog says so.
- The phone must be unlocked during a sync, because the app's files are protected while it is locked. An automation that runs on a locked phone syncs nothing and says so.
- The macOS firewall blocks incoming connections to an unsigned `vault-link`. The owner has to allow it.
- Someone on the same network can keep the connection slots busy and so delay a sync. They cannot read or change files.
- This is not a backup. A bad edit syncs too. Keep Time Machine or another copy.
- The pairing code is a permanent credential until `unpair`. It is not single use and works from more than one device.
- Every paired phone can use every shared folder.
- Whole files up to the size limit are held in memory during a sync.
- The tool listens on all network interfaces unless `serve --bind <address>` names one.
- The host inside a pairing code is not restricted to private addresses. Only scan a code you made yourself.
- The Mac identity (certificate and key) is protected by file permissions (0600 files, 0700 folder), not by the Keychain.

## Post-quantum notes

- The link uses TLS 1.3 from the operating system.
- On iOS 26 and macOS 26 or later at both ends, the system offers and selects the hybrid X25519MLKEM768 key exchange by default (source: Apple support article 122756 and the Apple Platform Security guide, TLS security).
- The project's minimum versions are iOS 26 and macOS 26, so both ends offer the hybrid key exchange.
- The code does not require or check the negotiated key exchange. The server still accepts a classical key exchange from a client that does not offer the hybrid one.
- The Mac's certificate is classical ECDSA P-256. It cannot be broken retroactively.
- No reusable credential crosses the wire. A recorded classical session that is decrypted later reveals the file contents of that session only.
