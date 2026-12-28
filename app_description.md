# Cliply: product and design description

Cliply is a small, offline Android app for text you use again and again: replies,
addresses, links, code and messages with blanks to fill in. You save a clip once
and copy it back with one tap. README.md covers building and the code.

## What it does

- **Save on purpose.** Type a clip, paste one, or share text to Cliply from
  another app. Cliply never watches or records the clipboard.
- **Reuse.** Copy, share or open a clip from its card.
- **Smart Templates.** Text with `{{fields}}`. Fill them in, check the preview,
  then copy or share the result. The values are not saved.
- **Organize.** Text, Link, Code and Template types, favorites, pins, search,
  filters, sorting, and a list or grid.
- **Backup.** Export to and import from a JSON file the user chooses. The file is
  not encrypted.

There are no accounts, ads, analytics, network access or runtime permissions.

## Design

Content first: quiet surfaces, one violet accent, and no gradients, glows or
decoration. Values live in `lib/theme/app_theme.dart`; change them there.

| | Light | Dark |
|---|---|---|
| Background | `#F7F7FA` | `#131316` |
| Accent | `#5B4BE8` | `#A79CFF` |

- **Type:** Inter, bundled. Code clips use the system monospace font.
- **Touch targets:** at least 48 dp.
- **Layouts:** 320 dp phones to tablets, landscape, and 200% text.
- **Brand mark:** a clipboard page with a folded corner. Masters are in
  `branding/`; the brand violet is only for the icon and logo.
