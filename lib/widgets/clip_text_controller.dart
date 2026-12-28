import 'package:cliply/logic/template.dart';
import 'package:flutter/material.dart';

/// Styles parts of the text while it is being edited. Only the display changes;
/// the text itself never does.
class ClipTextController extends TextEditingController {
  ClipTextController({super.text});

  /// Flutter draws a tab as one narrow space. When on, tabs are shown about
  /// four characters wide.
  bool expandTabs = false;

  /// Style for `{{fields}}`, or null to leave them plain.
  TextStyle? fieldStyle;

  static final RegExp _tabs = RegExp(r'\t+');

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final field = fieldStyle;
    final styled = <(TextRange, TextStyle)>[
      if (expandTabs)
        for (final m in _tabs.allMatches(text))
          (
            TextRange(start: m.start, end: m.end),
            // A monospace character is about 0.6 em wide.
            TextStyle(letterSpacing: (style?.fontSize ?? 14) * 0.6 * 3),
          )
      else if (field != null)
        for (final range in ClipTemplate.fieldRanges(text)) (range, field),
    ];
    if (styled.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    // The word the keyboard is still composing keeps its usual underline, even
    // where it overlaps a styled range.
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final children = <TextSpan>[];
    void add(int start, int end, TextStyle? own) {
      if (start >= end) return;
      final cuts = [
        start,
        if (composing.start > start && composing.start < end) composing.start,
        if (composing.end > start && composing.end < end) composing.end,
        end,
      ];
      for (var i = 0; i + 1 < cuts.length; i++) {
        final underlined =
            !composing.isCollapsed &&
            cuts[i] >= composing.start &&
            cuts[i + 1] <= composing.end;
        children.add(
          TextSpan(
            text: text.substring(cuts[i], cuts[i + 1]),
            style: underlined
                ? (own ?? const TextStyle()).copyWith(
                    decoration: TextDecoration.underline,
                  )
                : own,
          ),
        );
      }
    }

    var offset = 0;
    for (final (range, own) in styled) {
      add(offset, range.start, null);
      add(range.start, range.end, own);
      offset = range.end;
    }
    add(offset, text.length, null);
    return TextSpan(style: style, children: children);
  }
}
