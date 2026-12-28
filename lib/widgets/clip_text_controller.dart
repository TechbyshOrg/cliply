import 'package:flutter/material.dart';

/// Flutter draws a tab as one narrow space. When [expandTabs] is on, tabs are
/// shown about four characters wide; the text itself is never changed.
class ClipTextController extends TextEditingController {
  ClipTextController({super.text});

  bool expandTabs = false;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    if (!expandTabs || !composing.isCollapsed || !text.contains('\t')) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    // A monospace character is about 0.6 em wide.
    final wide = TextStyle(letterSpacing: (style?.fontSize ?? 14) * 0.6 * 3);
    final children = <TextSpan>[];
    var start = 0;
    for (final tabs in RegExp(r'\t+').allMatches(text)) {
      if (tabs.start > start) {
        children.add(TextSpan(text: text.substring(start, tabs.start)));
      }
      children.add(TextSpan(text: tabs[0], style: wide));
      start = tabs.end;
    }
    if (start < text.length) {
      children.add(TextSpan(text: text.substring(start)));
    }
    return TextSpan(style: style, children: children);
  }
}
