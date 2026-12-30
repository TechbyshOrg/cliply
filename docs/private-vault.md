# Private Vault

How the vault protects its content, and what to keep true when changing it. The backup file is
described in [vault-backup-format.md](vault-backup-format.md).

## Shape

Everything that matters for security is native, in
`android/app/src/main/kotlin/com/techbysh/cliply/vault`. Flutter draws the screens
(`lib/vault`) and asks for one thing at a time over the `cliply/vault` channel.

| File | Job |
|---|---|
| `VaultEngine` | Sessions, locking, passwords, attempt limit, items, restore. Plain Kotlin, tested on the JVM |
| `VaultCrypto` | AES-256-GCM (Android's provider) and Argon2id (Bouncy Castle, called directly) |
| `SqliteVaultStorage` | `vault.db` in `noBackupFilesDir`: ciphertext, random ids and revision numbers |
| `VaultBackup` | The `.cliplyvault` file |
| `VaultBiometrics` | The optional Keystore key and Android's prompt |
| `VaultClipboard` | Copies marked as sensitive, and what Android says about them later |
| `ClipTracker` | When a copy may be cleared, and what may be said about it. Plain Kotlin, tested on the JVM |
| `VaultScreen` | Screenshot and Recents protection, and the native cover |
| `VaultBridge` | The channel, the activity's life, and file pickers |

## Keys

A random 256-bit vault key encrypts every item, the index, settings and an unsaved draft, each
with its own nonce. The master password, through Argon2id (46 MiB, 2 passes), wraps that key.
Biometric unlock adds a second copy, wrapped by a Keystore key that needs a strong biometric for
every use, lives in secure hardware, and is cancelled by Android when biometrics change.

Passwords are Unicode NFC, then UTF-8. Changing the password makes a new vault key and encrypts
everything again.

## Rules

- Every operation carries the ticket of the session it began in. Locking changes the ticket, so
  late results from a worker thread or a prompt are refused. Check it again before committing and
  before answering.
- `enter` sets `FLAG_SECURE` before the first vault frame, and `leave` clears it only after three
  frames without vault content. Below Android 13, Flutter's surface is also marked by hand, because
  it doesn't inherit the flag in recordings.
- The vault locks on Home, Recents, the assistant and the screen turning off. From Android 12,
  Recents can show the running app itself without pausing it, so `VaultBridge` also listens for
  Android's own signal that these are opening.
- A decrypted backup waiting for a choice counts as an open vault: it closes when idle or on
  leaving.
- An unfinished item is encrypted the moment it changes, while the vault is still open, and only
  its ciphertext waits to be written. So it survives locking right after the last key, and nothing
  is accepted from an expired session. Text the keyboard hasn't handed over yet can't be kept.
- A discard is accepted even just after locking, because removing a draft needs no key. Answer a
  save or a discard only when it is on disk, and never let a later one hide that it failed.
- Look at the clipboard before every attempt to clear it, including retries, and say that it was
  cleared only after looking again. If Android refuses to show it, say that the copy may still be
  there and keep following it. Three tries each time Cliply comes to the front, no wakeups.
- A wrong password, damage and a newer format are three different answers. Damage is reported and
  never repaired or deleted without the person's choice.
- New vaults are built in `vault-next.db`, read back, and renamed into place.
- Errors are codes. Nothing in the vault logs, and no secret goes into an exception, a route name
  or saved instance state.
- Never change or reuse the ids of `ItemType`, `Field` or `Kind`, or a stored setting's order.
- `lib/vault` may not use clips, drafts or preferences, and the rest of the app may import only
  `vault_entry_point.dart`. A test checks both.
- `res/raw/common_passwords.bin` holds the first 5 bytes of the SHA-256 of the 5,000 most common
  passwords of 15 or more characters in the SecLists collection (MIT).

## Limits, by design

An unlocked vault can't be protected from a phone whose system is compromised, from a harmful
keyboard, or from an accessibility service the person has allowed. The keyboard is another app's
window: a screen recording can show it and the keys being pressed, even though the vault stays
black. Dart strings can't be erased from memory on demand. A change to stored data is detected,
but putting back an older genuine copy of the file, the settings or a draft isn't.

Android would let Cliply clear the clipboard from the background, but not look at it first. Cliply
doesn't clear what it can't recognise as its own copy, so an expired copy waits until Cliply is in
front again, unless Android or another app replaces it first. Looking and clearing are two calls:
something copied exactly between them would be cleared too.

## Tests

```sh
flutter test test/vault_test.dart
cd android && ./gradlew :app:testDebugUnitTest
```

`android/gradlew` is created by the first Flutter build. What needs a real phone: hardware-backed
biometrics, and recording protection on Android 12 and earlier.
