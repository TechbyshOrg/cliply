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
- The unsaved draft lives in its own file, `draft.json`, so that the Android
  backup rules in `res/xml` can leave it out. Rename it in both places.
- The icon files come from the masters in `branding/`; don't generate them with
  a package. `lib/widgets/cliply_logo.dart` draws the same mark in the app.
- Release tags must match the version in `pubspec.yaml`, and pushing one publishes a
  release. To sign without publishing, run `tool/sign-release.ps1` on the computer that
  holds the key, or see `docs/signing-a-release-candidate.md` to sign on GitHub.

Inter is bundled under the SIL Open Font License (`assets/fonts/Inter-OFL.txt`).
