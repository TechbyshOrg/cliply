# Changelog

## 1.4.0 (in development)

### Added
- Private Vault: an encrypted place for logins, Wi-Fi details and private text,
  opened with a master password and, if you like, your fingerprint or face.
- Password generator, private search, and a timer after which Cliply tries to clear
  a copied secret. Android allows that only while Cliply is open.
- Encrypted vault backup and restore, separate from the clip export.
- Move a clip into the vault, and a warning before saving copied text that another
  app marked as a secret.

### Changed
- Cliply now asks for the biometric permission, used only if you turn it on for the
  vault. It still has no internet access.

## 1.3.0 (2026-12-28)

Released on [Google Play](https://play.google.com/store/apps/details?id=com.techbysh.cliply).
Clips saved in 1.2.0 are kept when you update.

### Added
- Smart Templates: write `{{fields}}` once, fill them in and copy or share the
  result with a live preview.
- Share to Cliply from other apps, and share or open clips from Cliply.
- Export clips to a file and import them again. The file is not encrypted.
- Paste button for saving copied text in one step.
- Warning when the same text is already saved.
- Undo after deleting, including several clips at once.

### Changed
- New icon, launch screen and design in light and dark.
- Full-page editor. Code keeps its tabs, spaces and line breaks.
- Better support for large text, small screens, landscape and tablets.

### Fixed
- Unsaved text is kept if Android closes the app.
- Storage problems are reported and never erase clips.
