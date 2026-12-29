<p align="center">
  <img src="branding/Cliply-Rounded.svg" width="96" alt="Cliply icon">
</p>

<h1 align="center">Cliply</h1>

<p align="center">Save text, links and code once, then reuse them in a tap.</p>

<p align="center">
  <a href="https://play.google.com/store/apps/details?id=com.techbysh.cliply"><strong>Get Cliply on Google Play</strong></a>
</p>

Cliply is an offline Android app for the text you use again and again: replies,
addresses, links, code and messages with blanks to fill in. You choose what to
save. It never records your clipboard in the background.

The current version is **1.3.0**, for Android 7.0 and later. See the
[changelog](CHANGELOG.md) for what's new.

## Features

- **Quick reuse:** copy a clip with one tap, share it, or open a saved link.
- **Smart Templates:** write `{{name}}` or any other field in a clip, then fill in
  the blanks and check the live preview before you copy or share.
- **Save from anywhere:** type, paste, or share text to Cliply from another app.
- **Organization:** text, link, code and template types, pins, favorites, search,
  filters, sorting, and list or grid view.
- **Code kept intact:** tabs, spaces and line breaks stay as you wrote them.
- **Backup:** export clips to a file and import them again. The file is not
  encrypted.
- **Light and dark themes**, with support for large text, landscape and tablets.

## Privacy

Cliply has no accounts, ads or analytics, and doesn't use the internet or ask for
any permissions. Clips are stored on the device, and Android's own backup can
include them if it is turned on. Cliply is not a password manager. Read the
[privacy policy](https://www.techbysh.com/cliply/privacy_policy.html).

## Development

Flutter 3.44.8 (the version CI uses).

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
```

The vault's native code has its own tests, which need one Flutter build first:

```sh
cd android && ./gradlew :app:testDebugUnitTest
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
| `lib/vault`, `android/…/vault` | Private Vault, in development for 1.4.0. See [docs/private-vault.md](docs/private-vault.md) |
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
