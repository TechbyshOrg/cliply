import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/logic/template.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Fills in a template. The stored template is never changed, and the values
/// live only in this page: they are not saved, logged or restored.
class UseTemplatePage extends StatefulWidget {
  const UseTemplatePage({
    super.key,
    required this.item,
    required this.platform,
  });

  final Item item;
  final PlatformBridge platform;

  @override
  State<UseTemplatePage> createState() => _UseTemplatePageState();
}

class _UseTemplatePageState extends State<UseTemplatePage> {
  late final ClipTemplate _template = ClipTemplate.parse(widget.item.content);
  late final Map<String, TextEditingController> _values = {
    for (final name in _template.placeholders) name: TextEditingController(),
  };
  late final Map<String, FocusNode> _focus = {
    for (final name in _template.placeholders) name: FocusNode(),
  };

  /// The values last copied or shared; leaving with these is safe.
  Map<String, String>? _used;
  bool _confirming = false;

  @override
  void dispose() {
    for (final controller in _values.values) {
      controller.dispose();
    }
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  List<String> get _empty => [
    for (final entry in _values.entries)
      if (entry.value.text.isEmpty) entry.key,
  ];

  /// Whether leaving now would lose typing that hasn't been used yet.
  bool get _hasUnusedValues {
    final typed = _values.values.any((c) => c.text.trim().isNotEmpty);
    return typed && !mapEquals(_used, _current);
  }

  Map<String, String> get _current => {
    for (final entry in _values.entries) entry.key: entry.value.text,
  };

  Future<void> _requestClose() async {
    if (_confirming) return;
    _confirming = true;
    final discard = await confirm(
      context,
      title: 'Discard what you filled in?',
      message:
          'You haven’t copied or shared this text yet, and Cliply doesn’t keep '
          'the details you typed.',
      cancelLabel: 'Keep editing',
      confirmLabel: 'Discard',
      destructive: true,
    );
    _confirming = false;
    if (discard && mounted) Navigator.of(context).pop();
  }

  /// The final text, or null if the user went back to fill in empty fields.
  Future<String?> _output() async {
    final empty = _empty;
    if (empty.isNotEmpty) {
      final labels = empty.map(ClipTemplate.fieldLabel).join(', ');
      final leaveBlank = await confirm(
        context,
        title: empty.length == 1
            ? 'Leave a field blank?'
            : 'Leave fields blank?',
        message: 'Not filled in: $labels.',
        cancelLabel: 'Fill in',
        confirmLabel: 'Leave blank',
      );
      if (!leaveBlank) {
        if (mounted) _focus[empty.first]?.requestFocus();
        return null;
      }
    }
    return _template.render(_current);
  }

  Future<void> _copy() async {
    final text = await _output();
    if (text == null || !mounted) return;
    if (await copyText(context, text)) _markUsed();
  }

  Future<void> _share() async {
    final text = await _output();
    if (text == null || !mounted) return;
    final shared = await guardPlatform(context, () async {
      await widget.platform.shareText(text);
      return true;
    });
    if (shared == true) _markUsed();
  }

  void _markUsed() {
    if (mounted) setState(() => _used = _current);
  }

  @override
  Widget build(BuildContext context) {
    // A landscape phone with its keyboard open: every line of height goes to
    // the field, so the actions move up beside the title.
    final size = MediaQuery.sizeOf(context);
    final short =
        size.width >= 480 &&
        size.height - MediaQuery.viewInsetsOf(context).bottom < 300;
    return ListenableBuilder(
      listenable: Listenable.merge(_values.values),
      builder: (context, child) => PopScope(
        canPop: !_hasUnusedValues,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _requestClose();
        },
        child: child!,
      ),
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            displayLabel(widget.item),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (short) ...[
              _shareButton(),
              const SizedBox(width: Space.s),
              _copyButton(),
              const SizedBox(width: Space.l),
            ],
          ],
        ),
        body: SafeArea(
          bottom: short,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Beside the fields, pinned under them, or (on very short
              // screens) after them. The fields keep the same place in the
              // tree, so opening the keyboard never costs them the focus.
              final beside = constraints.maxWidth >= 640;
              final pinned = !beside && constraints.maxHeight >= 340;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(
                              Space.l,
                              Space.s,
                              Space.l,
                              Space.l,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildFields(),
                                if (!beside && !pinned) _buildPreview(context),
                              ],
                            ),
                          ),
                        ),
                        if (pinned)
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: constraints.maxHeight * 0.45,
                            ),
                            child: _panel(context),
                          ),
                      ],
                    ),
                  ),
                  if (beside)
                    Expanded(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: _panel(context, beside: true),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        bottomNavigationBar: short
            ? null
            : BottomBar(
                color: Theme.of(context).colorScheme.surface,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.l,
                    vertical: Space.s,
                  ),
                  child: Row(
                    children: [
                      _shareButton(),
                      const SizedBox(width: Space.s),
                      Expanded(child: _copyButton()),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _shareButton() => OutlinedButton.icon(
    onPressed: _share,
    icon: const Icon(Icons.share_outlined, size: 18),
    label: const Text('Share'),
  );

  Widget _copyButton() => FilledButton.icon(
    onPressed: _copy,
    icon: const Icon(Icons.copy_rounded, size: 18),
    label: const Text('Copy'),
  );

  Widget _buildFields() {
    final theme = Theme.of(context);
    final names = _template.placeholders;
    if (names.isEmpty) {
      return Text(
        'This template has no fields, so it’s ready to copy or share. '
        'Edit it to add some.',
        style: theme.textTheme.bodyMedium,
      );
    }
    // Without a group, Next skips fields scrolled out of view and lands on Share.
    return FocusTraversalGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, name) in names.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Read out with the field itself, below.
                  ExcludeSemantics(
                    child: GestureDetector(
                      onTap: _focus[name]!.requestFocus,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          ClipTemplate.fieldLabel(name),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    label: ClipTemplate.fieldLabel(name),
                    child: TextField(
                      controller: _values[name],
                      focusNode: _focus[name],
                      autofocus: index == 0,
                      minLines: 1,
                      maxLines: 4,
                      keyboardType: TextInputType.text,
                      textCapitalization: TextCapitalization.sentences,
                      // Leaves room for the label above when scrolled to.
                      scrollPadding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
                      textInputAction: index == names.length - 1
                          ? TextInputAction.done
                          : TextInputAction.next,
                      decoration: InputDecoration(
                        fillColor: theme.colorScheme.surface,
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(Corner.control),
                          borderSide: BorderSide(
                            color: theme.colorScheme.outlineVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// The preview on its own surface, scrolling when it is long.
  Widget _panel(BuildContext context, {bool beside = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: beside
          ? const EdgeInsets.fromLTRB(0, Space.s, Space.l, Space.l)
          : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: beside ? BorderRadius.circular(Corner.card) : null,
        border: beside
            ? Border.all(color: scheme.outlineVariant)
            : Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, Space.m),
        child: _buildPreview(context),
      ),
    );
  }

  Widget _buildPreview(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge(_values.values),
      builder: (context, _) {
        final left = _empty.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: Space.s,
              children: [
                Text(
                  'Preview',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_values.isNotEmpty)
                  Text(
                    left == 0
                        ? 'Ready to use'
                        : left == 1
                        ? '1 field left'
                        : '$left fields left',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: left == 0 ? AppTheme.success(context) : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(
                children: [
                  for (final segment in _template.segments)
                    if (segment.name == null)
                      TextSpan(text: segment.text)
                    else if (_values[segment.name]!.text.isEmpty)
                      TextSpan(
                        text: ClipTemplate.fieldLabel(segment.name!),
                        style: TextStyle(
                          color: scheme.onPrimaryContainer,
                          backgroundColor: scheme.primaryContainer,
                        ),
                      )
                    else
                      TextSpan(
                        text: _values[segment.name]!.text,
                        style: TextStyle(
                          color: scheme.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                ],
              ),
              style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
            ),
          ],
        );
      },
    );
  }
}
