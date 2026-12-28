import 'dart:ui' show TextRange;

/// A piece of a template: literal text, or a placeholder named [name].
class TemplateSegment {
  const TemplateSegment.literal(this.text) : name = null;
  const TemplateSegment.placeholder(this.text, String this.name);

  /// The source text, including braces for placeholders.
  final String text;
  final String? name;
}

/// Parses `{{placeholder}}` text. This is plain substitution: nothing is ever
/// evaluated, and anything that is not a valid placeholder stays literal.
class ClipTemplate {
  ClipTemplate._(this.segments, this.placeholders, this.hasMalformed);

  factory ClipTemplate.parse(String source) {
    final segments = <TemplateSegment>[];
    final names = <String>{}; // Insertion-ordered.
    var malformed = false;
    var offset = 0;

    void literal(String text) {
      if (text.isEmpty) return;
      segments.add(TemplateSegment.literal(text));
      if (text.contains('{{') || text.contains('}}')) malformed = true;
    }

    for (final match in _placeholder.allMatches(source)) {
      literal(source.substring(offset, match.start));
      final name = match[1]!.trim();
      names.add(name);
      segments.add(TemplateSegment.placeholder(match[0]!, name));
      offset = match.end;
    }
    literal(source.substring(offset));
    return ClipTemplate._(segments, names.toList(growable: false), malformed);
  }

  static const int maxNameLength = 40;

  // Letters, marks and digits of any script (plus the joiners Malayalam and
  // other Indic scripts need), then spaces, underscores, dots and hyphens.
  static const String _name =
      r'[\p{L}\p{N}_][\p{L}\p{M}\p{N}_ .\-\u200C\u200D]{0,39}';
  static final RegExp _placeholder = RegExp(
    '(?<!\\{)\\{\\{[ \\t]*($_name)[ \\t]*\\}\\}(?!\\})',
    unicode: true,
  );
  static final RegExp _nameOnly = RegExp('^$_name\$', unicode: true);

  final List<TemplateSegment> segments;

  /// Unique placeholder names, in order of first appearance.
  final List<String> placeholders;

  /// Whether stray or invalid double braces were left as literal text.
  final bool hasMalformed;

  static bool isValidName(String name) => _nameOnly.hasMatch(name.trim());

  static bool hasPlaceholders(String source) => _placeholder.hasMatch(source);

  /// Where the valid placeholders are, for highlighting.
  static Iterable<TextRange> fieldRanges(String source) => _placeholder
      .allMatches(source)
      .map((match) => TextRange(start: match.start, end: match.end));

  /// Substitutes in a single pass, so braces inside a value are never expanded.
  String render(Map<String, String> values) => segments
      .map((s) => s.name == null ? s.text : values[s.name] ?? s.text)
      .join();

  /// `order_id` -> `Order id`, for form labels.
  static String fieldLabel(String name) {
    final words = name.replaceAll('_', ' ').trim();
    if (words.isEmpty) return name;
    return words[0].toUpperCase() + words.substring(1);
  }
}
