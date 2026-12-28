# Cliply

A small, offline Android app for saving text you use often and copying it back
with one tap. No accounts, ads, analytics or permissions.

## Development

Flutter 3.44.8 (the version CI uses).

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
```

Build a review copy that installs next to the Play Store app, with its own data
and debug signing:

```sh
flutter build apk --release -P cliplyPreview=true
```

## Layout

| Path | Contents |
|---|---|
| `lib/data` | Clip storage, preferences, backup format |
| `lib/logic` | Templates, search and sort, labels, link checks (no UI) |
| `lib/pages`, `lib/widgets` | Screens and shared widgets |
| `lib/platform`, `MainActivity.kt` | Android share sheet, browser and file picker |

Rules worth knowing before changing things:

- Clips are Hive records (`lib/models/item.dart`). Never renumber or reuse a
  `HiveField`, and keep the stored type key `note`.
- The activity must stay `singleTask`. A second instance would open the
  database twice.
- Release tags must match the version in `pubspec.yaml`.

Inter is bundled under the SIL Open Font License (`assets/fonts/Inter-OFL.txt`).
