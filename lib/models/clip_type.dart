import 'package:flutter/material.dart';

/// User-facing clip types. [key] is what is stored on disk and in backups;
/// `note` predates the "Clip" terminology and must not be renamed.
enum ClipType {
  text('note', 'Text', Icons.notes_rounded),
  link('link', 'Link', Icons.link_rounded),
  code('code', 'Code', Icons.code_rounded),
  template('template', 'Template', Icons.dynamic_form_outlined);

  const ClipType(this.key, this.label, this.icon);

  final String key;
  final String label;
  final IconData icon;

  static ClipType fromKey(String? key) =>
      values.firstWhere((type) => type.key == key, orElse: () => ClipType.text);
}
