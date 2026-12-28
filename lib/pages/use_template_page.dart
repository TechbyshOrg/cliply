import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/logic/template.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/feedback.dart';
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

  /// The final text, or null if the user went back to fill in empty fields.
  Future<String?> _output() async {
    final empty = [
      for (final entry in _values.entries)
        if (entry.value.text.isEmpty) entry.key,
    ];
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
    return _template.render({
      for (final entry in _values.entries) entry.key: entry.value.text,
    });
  }

  Future<void> _copy() async {
    final text = await _output();
    if (text != null && mounted) await copyText(context, text);
  }

  Future<void> _share() async {
    final text = await _output();
    if (text != null && mounted) {
      await guardPlatform(context, () => widget.platform.shareText(text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = _buildFields();
    final preview = _buildPreview(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          displayLabel(widget.item),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 640
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _scroll([fields])),
                    Expanded(child: _scroll([preview])),
                  ],
                )
              : _scroll([fields, const SizedBox(height: 16), preview]),
        ),
      ),
      bottomNavigationBar: BottomBar(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _share,
                  icon: const Icon(Icons.share_outlined, size: 20),
                  label: const Text('Share'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _copy,
                  icon: const Icon(Icons.copy_rounded, size: 20),
                  label: const Text('Copy'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scroll(List<Widget> children) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _buildFields() {
    final names = _template.placeholders;
    if (names.isEmpty) {
      return Text(
        'This template has no fields, so it’s ready to copy or share. '
        'Edit it to add some.',
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    return Column(
      children: [
        for (final (index, name) in names.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: TextField(
              controller: _values[name],
              focusNode: _focus[name],
              autofocus: index == 0,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.text,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: index == names.length - 1
                  ? TextInputAction.done
                  : TextInputAction.next,
              decoration: InputDecoration(
                labelText: ClipTemplate.fieldLabel(name),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Preview', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: ListenableBuilder(
            listenable: Listenable.merge(_values.values),
            builder: (context, _) => Text.rich(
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
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                ],
              ),
              style: theme.textTheme.bodyLarge,
            ),
          ),
        ),
      ],
    );
  }
}
