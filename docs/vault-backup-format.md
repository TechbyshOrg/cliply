# The `.cliplyvault` backup format

Version 1. This document is enough to open a backup without Cliply, given its password.
[VaultBackup.kt](../android/app/src/main/kotlin/com/techbysh/cliply/vault/VaultBackup.kt) is the
implementation; a file written by separate code from this description is part of its tests.

All integers are big-endian and signed unless marked `u8`. `bytes` means an `i32` length followed
by that many bytes. Text is UTF-8. Times are milliseconds since 1970 UTC.

## File

| Part | Size | Content |
|---|---|---|
| Magic | 11 | ASCII `CLIPLYVAULT` |
| Format | 1 | `u8`, 1 |
| Memory | 4 | `i32`, Argon2id memory in KiB (written as 47104) |
| Iterations | 4 | `i32`, Argon2id passes (written as 4) |
| Lanes | 1 | `u8`, Argon2id parallelism (written as 1) |
| Salt | 16 | Random for every file |
| Seal version | 1 | `u8`, 1 |
| Nonce | 12 | Random for every file |
| Ciphertext | variable | AES-256-GCM, 16-byte tag at the end |
| Digest | 32 | SHA-256 of every byte before it |

The first 37 bytes, magic to salt, are the header.

## Opening a file

1. Refuse a file over 24 MB, with another magic, or with a later format number.
2. Compare the digest. A mismatch means damage in storage or transfer. It is not a security check,
   because anyone can recompute it; step 5 is.
3. Refuse settings outside 19456 to 131072 KiB, 2 to 12 iterations or 1 to 4 lanes. This comes
   before any key is derived, so a forged file can't exhaust memory.
4. Key = Argon2id version 0x13 (password, salt, settings), 32 bytes. The password is Unicode NFC,
   then UTF-8. Spaces and case are kept exactly.
5. Decrypt with AES-256-GCM, passing the 37-byte header as additional data. Failure means a wrong
   password or a file altered on purpose, and the two can't be told apart.
6. The result is an `i32` length, that many bytes of content, then zeros up to a multiple of 256.

## Content

| Field | Type |
|---|---|
| Created | `i64` |
| Number of items | `i32`, at most 5000 |
| Items | one after another |

Each item:

| Field | Type |
|---|---|
| Identity | 16 bytes, unique in the file |
| Type | `u8`: 1 login, 2 Wi-Fi, 3 private text |
| Created, updated | `i64`, `i64` |
| Number of fields | `u8` |
| Fields | each a `u8` number and `bytes`; no number twice |

| Number | Field | Used by |
|---|---|---|
| 1 | Name, required | all |
| 2 | Username | login |
| 3 | Password | login, Wi-Fi |
| 4 | Website | login |
| 5 | Note | login |
| 6 | Network name | Wi-Fi |
| 7 | Security type | Wi-Fi |
| 8 | Text | private text |

An unknown type or field, a repeated identity or leftover content makes the whole file invalid.
Nothing is restored from a file that isn't valid from start to finish.

## What a file shows without its password

That it is a Cliply vault backup, its Argon2id settings, and its size to the nearest 256 bytes.
The number of items, their names and the date it was made are encrypted. File names and dates kept
by the storage it is saved to are outside Cliply's control.

## Changing the format

Type and field numbers are never reused. Any change that version 1 readers can't understand gets a
new format number, and Cliply keeps reading every version it has written.
