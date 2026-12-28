import 'package:cliply/models/item.dart';

const int _labelLimit = 100;
const int _previewLimit = 600;

final RegExp _whitespace = RegExp(r'\s+');
final RegExp _blankLines = RegExp(r'\n(?:[^\S\n]*\n)+');

/// The name shown for a clip: its title, or its first non-blank line.
/// Derived on the fly and never written back to the title field.
String displayLabel(Item item) {
  final title = item.title.trim();
  if (title.isNotEmpty) return title;
  return labelFromContent(item.content);
}

String labelFromContent(String content) {
  final start = _firstTextOffset(content);
  if (start == -1) return 'Untitled clip';
  final line = content.substring(start, _lineEnd(content, start));
  final collapsed = safeTruncate(
    line,
    _labelLimit * 4,
  ).trim().replaceAll(_whitespace, ' ');
  return collapsed.length > _labelLimit
      ? '${safeTruncate(collapsed, _labelLimit)}…'
      : collapsed;
}

/// Card preview text. For untitled clips the first line is already the label,
/// so the preview continues after it. Bounded so huge clips stay cheap to lay out.
String previewText(Item item) {
  final content = item.content;
  var start = 0;
  if (item.title.trim().isEmpty) {
    final first = _firstTextOffset(content);
    if (first == -1) return '';
    start = _lineEnd(content, first);
  }
  // Skip blank lines but keep the indentation of the first visible line.
  while (start < content.length) {
    final end = _lineEnd(content, start);
    if (content.substring(start, end).trim().isNotEmpty) break;
    start = end + 1;
  }
  if (start >= content.length) return '';
  final end = start + _previewLimit < content.length
      ? start + _previewLimit
      : content.length;
  final preview = _withoutSplitPair(content, start, end).trimRight();
  // Blank lines waste the few lines a card has; the clip itself keeps them.
  return preview.replaceAll(_blankLines, '\n');
}

String safeTruncate(String value, int limit) =>
    value.length <= limit ? value : _withoutSplitPair(value, 0, limit);

String _withoutSplitPair(String value, int start, int end) {
  if (end < value.length && end > start) {
    final last = value.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
  }
  return value.substring(start, end);
}

int _firstTextOffset(String content) => content.indexOf(RegExp(r'\S'));

int _lineEnd(String content, int from) {
  final end = content.indexOf('\n', from);
  return end == -1 ? content.length : end;
}

/// Returns the URI when [text] is nothing but a single http(s) address.
/// Every other scheme is rejected.
Uri? parseWebLink(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.length > 8192) return null;
  if (_whitespace.hasMatch(trimmed)) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
    return null;
  }
  final host = uri.host;
  if (host.isEmpty) return null;
  final looksReal =
      host == 'localhost' ||
      host.contains(':') || // IPv6
      (host.contains('.') && !host.startsWith('.') && !host.contains('..'));
  return looksReal ? uri : null;
}

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "Today", "Yesterday", "3 Dec" or "3 Dec 2024", by calendar day. The time is
/// supplied by the caller so it can follow the device's 12/24-hour setting.
String dateLabel(DateTime date, {required DateTime now, String? time}) {
  // UTC midnights, so daylight-saving changes cannot shift the day count.
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
  final suffix = time == null ? '' : ', $time';
  if (days == 0) return 'Today$suffix';
  if (days == 1) return 'Yesterday$suffix';
  final day = '${date.day} ${_months[date.month - 1]}';
  return date.year == now.year ? day : '$day ${date.year}';
}
