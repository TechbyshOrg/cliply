import 'dart:async';

import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/data/draft_store.dart';
import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/logic/template.dart';
import 'package:cliply/models/clip_type.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/clip_text_controller.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:cliply/widgets/type_selector.dart';
import 'package:flutter/material.dart';

/// How the editor closed. A null route result means nothing was saved.
class EditorResult {
  const EditorResult.saved(this.message) : openExisting = null;
  const EditorResult.openExisting(Item this.openExisting) : message = null;

  final String? message;
  final Item? openExisting;
}

enum _DuplicateChoice { openExisting, keepSeparate, cancel }

class ClipEditorPage extends StatefulWidget {
  const ClipEditorPage({
    super.key,
    required this.store,
    required this.prefs,
    required this.platform,
    this.item,
    this.draft,
    this.isIncomingShare = false,
  });

  final ClipStore store;
  final AppPrefs prefs;
  final PlatformBridge platform;

  /// The clip being edited, or null when creating one.
  final Item? item;

  /// Content to start from instead of [item]: a restored draft or shared text.
  /// Counts as unsaved until the user saves it.
  final ClipDraft? draft;
  final bool isIncomingShare;

  @override
  State<ClipEditorPage> createState() => ClipEditorPageState();
}

class ClipEditorPageState extends State<ClipEditorPage>
    with WidgetsBindingObserver {
  static const String _example =
      'Hi {{name}},\n\n'
      'Your order #{{order_id}} has been shipped.\n'
      'Expected delivery: {{date}}\n\n'
      'Thank you!';

  late final TextEditingController _title;
  late final ClipTextController _content;
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _contentFocus = FocusNode();

  late ClipType _type;
  late bool _pinned;
  late bool _favorite;

  /// Once the user picks a type, detection never changes it again.
  late bool _typeChosen;
  bool _saving = false;
  bool _closing = false;
  bool _confirming = false;
  bool _wasDirty = false;
  String? _contentError;
  String? _acceptedDuplicate;

  /// Storage key of the clip being edited.
  late final Object? _itemKey;

  bool get _isNew => widget.item == null;

  Timer? _draftTimer;

  /// Whether closing now would lose something the user would miss.
  bool get isDirty {
    final item = widget.item;
    if (item == null) {
      return _title.text.trim().isNotEmpty || _content.text.trim().isNotEmpty;
    }
    return _title.text != item.title ||
        _content.text != item.content ||
        _type != ClipType.fromKey(item.type) ||
        _pinned != item.pinned ||
        _favorite != item.favorite;
  }

  @override
  void initState() {
    super.initState();
    final (item, draft) = (widget.item, widget.draft);
    _itemKey = item == null ? null : widget.store.keyOf(item);
    _title = TextEditingController(text: draft?.title ?? item?.title ?? '');
    _content = ClipTextController(text: draft?.content ?? item?.content ?? '');
    _type = ClipType.fromKey(draft?.type ?? item?.type);
    _pinned = draft?.isPinned ?? item?.pinned ?? false;
    _favorite = draft?.isFavorite ?? item?.favorite ?? false;
    _typeChosen = !_isNew || (draft != null && !widget.isIncomingShare);
    _detectType();
    _wasDirty = isDirty;
    _title.addListener(_onTextChanged);
    _content.addListener(_onTextChanged);
    WidgetsBinding.instance.addObserver(this);
    if (widget.isIncomingShare) {
      _scheduleDraft();
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkIncoming());
    }
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _content.dispose();
    _titleFocus.dispose();
    _contentFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) _saveDraft();
  }

  void _saveDraft() {
    _draftTimer?.cancel();
    if (_closing || _saving) return;
    final key = _itemKey;
    widget.prefs.saveDraft(
      isDirty
          ? ClipDraft(
              title: _title.text,
              content: _content.text,
              type: _type.key,
              isPinned: _pinned,
              isFavorite: _favorite,
              clipKey: key is int ? key : null,
            )
          : null,
    );
  }

  /// Leaving the app saves the draft at once; this covers a crash or an app
  /// update while the editor is on screen.
  void _scheduleDraft() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 1), _saveDraft);
  }

  /// Gives up this editor's content. From here on nothing, including a save
  /// already scheduled, can write the draft again.
  void dropDraft() {
    _closing = true;
    _draftTimer?.cancel();
    widget.prefs.saveDraft(null);
  }

  void _onTextChanged() {
    _scheduleDraft();
    final typeBefore = _type;
    _detectType();
    final dirty = isDirty;
    final clearError = _contentError != null && _content.text.trim().isNotEmpty;
    if (dirty != _wasDirty || clearError || typeBefore != _type) {
      setState(() {
        _wasDirty = dirty;
        if (clearError) _contentError = null;
      });
    }
  }

  void _detectType() {
    if (_typeChosen) return;
    _type = parseWebLink(_content.text) != null ? ClipType.link : ClipType.text;
  }

  static bool _isProse(ClipType type) =>
      type == ClipType.text || type == ClipType.template;

  void _chooseType(ClipType type) {
    final keyboardChanges = _isProse(type) != _isProse(_type);
    setState(() {
      _type = type;
      _typeChosen = true;
      _wasDirty = isDirty;
    });
    // Flutter does not send new correction and capitalisation settings to a
    // keyboard that is already open, so reconnect it.
    if (keyboardChanges && _contentFocus.hasFocus) {
      _contentFocus.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _contentFocus.requestFocus();
      });
    }
  }

  void _close([EditorResult? result]) {
    dropDraft();
    Navigator.of(context).pop(result);
  }

  Future<void> _requestClose() async {
    if (_confirming || _saving) return;
    if (!isDirty) return _close();
    _confirming = true;
    final discard = await confirm(
      context,
      title: _isNew ? 'Discard this clip?' : 'Discard changes?',
      message: _isNew
          ? 'It hasn’t been saved yet.'
          : 'Your changes to this clip haven’t been saved.',
      cancelLabel: 'Keep editing',
      confirmLabel: 'Discard',
      destructive: true,
    );
    _confirming = false;
    if (discard && mounted) _close();
  }

  Future<void> _checkIncoming() async {
    final existing = widget.store.findDuplicate(_content.text);
    if (existing == null || !mounted) return;
    final checked = _content.text;
    switch (await _askAboutDuplicate(existing, 'Save separately')) {
      case _DuplicateChoice.openExisting:
        if (mounted) _close(EditorResult.openExisting(existing));
      case _DuplicateChoice.keepSeparate:
        _acceptedDuplicate = checked;
      case _DuplicateChoice.cancel:
        if (mounted) _close();
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final content = _content.text;
    if (content.trim().isEmpty) {
      setState(() => _contentError = 'Add some text to save this clip');
      _contentFocus.requestFocus();
      return;
    }
    final item = widget.item;
    if (item != null && !isDirty) return _close();

    setState(() => _saving = true);
    try {
      final contentChanged = item == null || content != item.content;
      if (contentChanged && content != _acceptedDuplicate) {
        final existing = widget.store.findDuplicate(
          content,
          excludeKey: _itemKey,
        );
        if (existing != null) {
          final choice = await _askAboutDuplicate(
            existing,
            _isNew ? 'Save separately' : 'Save anyway',
          );
          if (!mounted) return;
          if (choice == _DuplicateChoice.openExisting) {
            return _close(EditorResult.openExisting(existing));
          }
          if (choice == _DuplicateChoice.cancel) return;
          _acceptedDuplicate = content;
        }
      }

      if (item == null) {
        await widget.store.create(
          title: _title.text,
          content: content,
          type: _type.key,
          isPinned: _pinned,
          isFavorite: _favorite,
        );
      } else {
        await widget.store.update(
          _itemKey,
          title: _title.text,
          content: content,
          type: _type == ClipType.fromKey(item.type) ? null : _type.key,
          isPinned: _pinned,
          isFavorite: _favorite,
        );
      }
      if (mounted) {
        _close(EditorResult.saved(_isNew ? 'Clip saved' : 'Changes saved'));
      }
    } catch (_) {
      if (mounted) {
        showError(
          context,
          'Couldn’t save. Your text is still here. Check your storage space '
          'and try again.',
        );
      }
    } finally {
      if (mounted && !_closing) {
        setState(() => _saving = false);
        _scheduleDraft(); // Skipped while saving.
      }
    }
  }

  Future<_DuplicateChoice> _askAboutDuplicate(
    Item existing,
    String keepLabel,
  ) async {
    final choice = await showDialog<_DuplicateChoice>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Already saved'),
        content: Text(
          'You have a clip with exactly the same text:\n\n'
          '“${displayLabel(existing)}”',
        ),
        actionsOverflowButtonSpacing: 4,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _DuplicateChoice.cancel),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, _DuplicateChoice.keepSeparate),
            child: Text(keepLabel),
          ),
          // When editing, leaving for the other clip would drop the changes.
          if (_isNew)
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, _DuplicateChoice.openExisting),
              child: const Text('Open existing'),
            ),
        ],
      ),
    );
    return choice ?? _DuplicateChoice.cancel;
  }

  /// Inserts at the cursor (or the end), so existing text is never replaced
  /// unless the user selected it.
  void _insert(String text) {
    final value = _content.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _content.value = TextEditingValue(
      text: value.text.replaceRange(selection.start, selection.end, text),
      selection: TextSelection.collapsed(offset: selection.start + text.length),
    );
  }

  Future<void> _paste() async {
    final text = await readClipboard(context);
    if (text != null && mounted) _insert(text);
  }

  Future<void> _insertField() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _FieldNameDialog(
        existing: ClipTemplate.parse(_content.text).placeholders,
      ),
    );
    if (name == null || !mounted) return;
    _insert('{{$name}}');
    _contentFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final paper = Theme.of(context).colorScheme.surface;
    return PopScope<EditorResult>(
      canPop: !isDirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: Scaffold(
        backgroundColor: paper,
        appBar: AppBar(
          backgroundColor: paper,
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: _requestClose,
          ),
          titleSpacing: 0,
          title: Text(_isNew ? 'New clip' : 'Edit clip'),
          actions: [
            IconButton(
              tooltip: _favorite ? 'Remove from favorites' : 'Add to favorites',
              isSelected: _favorite,
              icon: const Icon(Icons.star_outline_rounded),
              selectedIcon: Icon(
                Icons.star_rounded,
                color: AppTheme.favoriteColor(context),
              ),
              onPressed: () => setState(() => _favorite = !_favorite),
            ),
            IconButton(
              tooltip: _pinned ? 'Unpin' : 'Pin',
              isSelected: _pinned,
              icon: const Icon(Icons.push_pin_outlined),
              selectedIcon: Icon(
                Icons.push_pin_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              onPressed: () => setState(() => _pinned = !_pinned),
            ),
            const SizedBox(width: 4),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(64, 40),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Space.readable + 2 * Space.l,
              ),
              child: _buildFields(context),
            ),
          ),
        ),
        bottomNavigationBar: BottomBar(
          color: paper,
          child: _buildToolbar(context),
        ),
      ),
    );
  }

  Widget _buildFields(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isCode = _type == ClipType.code;
    _content
      ..expandTabs = isCode
      ..fieldStyle = _type == ClipType.template
          ? TextStyle(
              color: scheme.onPrimaryContainer,
              backgroundColor: scheme.primaryContainer,
            )
          : null;
    final isProse = _isProse(_type);
    const plain = InputDecoration(
      filled: false,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(vertical: Space.s),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
    );
    // The page itself is the writing area: everything below the last line
    // belongs to the content field too.
    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _focusEnd,
        // Not a lazy list: the text field must exist (and keep focus) even when
        // a short landscape screen leaves it below the fold.
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.l,
                Space.xs,
                Space.l,
                Space.xl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TypeSelector(selected: _type, onChanged: _chooseType),
                  ValueListenableBuilder(
                    valueListenable: _content,
                    builder: (context, value, _) =>
                        _buildHint(context, value.text),
                  ),
                  const SizedBox(height: Space.s),
                  TextField(
                    controller: _title,
                    focusNode: _titleFocus,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _contentFocus.requestFocus(),
                    style: theme.textTheme.titleMedium,
                    decoration: plain.copyWith(hintText: 'Title (optional)'),
                  ),
                  TextField(
                    controller: _content,
                    focusNode: _contentFocus,
                    autofocus: _isNew && widget.draft == null,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: isProse
                        ? TextCapitalization.sentences
                        : TextCapitalization.none,
                    autocorrect: isProse,
                    enableSuggestions: isProse,
                    smartDashesType: isProse
                        ? SmartDashesType.enabled
                        : SmartDashesType.disabled,
                    smartQuotesType: isProse
                        ? SmartQuotesType.enabled
                        : SmartQuotesType.disabled,
                    style: isCode
                        ? AppTheme.mono.copyWith(
                            fontSize: 14,
                            height: 1.55,
                            color: scheme.onSurface,
                          )
                        : theme.textTheme.bodyLarge,
                    decoration: plain.copyWith(
                      hintText: switch (_type) {
                        ClipType.text => 'Type or paste something to reuse',
                        ClipType.link => 'https://',
                        ClipType.code => 'Paste code or a command',
                        ClipType.template => 'Hi {{name}}, …',
                      },
                      errorText: _contentError,
                      errorStyle: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.error,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _focusEnd() {
    if (_contentFocus.hasFocus) return;
    _content.selection = TextSelection.collapsed(offset: _content.text.length);
    _contentFocus.requestFocus();
  }

  /// Guidance for the current type and content.
  Widget _buildHint(BuildContext context, String content) {
    final theme = Theme.of(context);
    Widget hint(String text, {String? action, VoidCallback? onAction}) =>
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.xs,
            children: [
              Text(
                text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (action != null)
                TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: onAction,
                  child: Text(action),
                ),
            ],
          ),
        );

    final hasBraces = content.contains('{{') || content.contains('}}');
    switch (_type) {
      case ClipType.template:
        if (content.trim().isEmpty) {
          return hint(
            'A message with blanks. Write it once, then fill in the {{fields}} '
            'each time you use it.',
            action: 'Try an example',
            onAction: () => _insert(_example),
          );
        }
        final template = ClipTemplate.parse(content);
        if (template.placeholders.isEmpty && !template.hasMalformed) {
          return hint('No fields yet. Use “Add field” below to insert one.');
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (template.placeholders.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Space.m),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      template.placeholders.length == 1
                          ? '1 field'
                          : '${template.placeholders.length} fields',
                      style: theme.textTheme.bodySmall,
                    ),
                    for (final name in template.placeholders)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.s,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          ClipTemplate.fieldLabel(name),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (template.hasMalformed)
              hint(
                'Some {{ }} aren’t valid fields and will stay as plain text. '
                'Field names can use letters, numbers and spaces.',
              ),
          ],
        );
      case ClipType.link:
        if (content.trim().isNotEmpty && parseWebLink(content) == null) {
          return hint(
            'This isn’t a single http or https address, so it can’t be opened '
            'as a link.',
          );
        }
        return _typeChosen || content.isEmpty
            ? const SizedBox.shrink()
            : hint('Link detected');
      case ClipType.text:
        if (hasBraces && ClipTemplate.hasPlaceholders(content)) {
          return hint(
            'Want to fill in the {{fields}} each time?',
            action: 'Make it a template',
            onAction: () => _chooseType(ClipType.template),
          );
        }
        return const SizedBox.shrink();
      case ClipType.code:
        return const SizedBox.shrink();
    }
  }

  Widget _buildToolbar(BuildContext context) {
    final theme = Theme.of(context);
    // The count gives way first, so the buttons are never cut off.
    final width =
        MediaQuery.sizeOf(context).width /
        MediaQuery.textScalerOf(context).scale(1);
    final showCount = width >= (_type == ClipType.template ? 400 : 300);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.xs,
        0,
        showCount ? Space.l : Space.xs,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _paste,
                    icon: const Icon(Icons.content_paste_rounded, size: 20),
                    label: const Text('Paste'),
                  ),
                  if (_type == ClipType.template)
                    TextButton.icon(
                      onPressed: _insertField,
                      icon: const Icon(Icons.add_box_outlined, size: 20),
                      label: const Text('Add field'),
                    ),
                  ValueListenableBuilder(
                    valueListenable: _content,
                    builder: (context, value, _) => Row(
                      children: [
                        IconButton(
                          tooltip: 'Copy text',
                          onPressed: value.text.isEmpty
                              ? null
                              : () => copyText(context, value.text),
                          icon: const Icon(Icons.copy_rounded, size: 20),
                        ),
                        IconButton(
                          tooltip: 'Share text',
                          onPressed: value.text.isEmpty
                              ? null
                              : () => guardPlatform(
                                  context,
                                  () => widget.platform.shareText(value.text),
                                ),
                          icon: const Icon(Icons.share_outlined, size: 20),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showCount) ...[
            const SizedBox(width: 8),
            ValueListenableBuilder(
              valueListenable: _content,
              builder: (context, value, _) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : Text(
                      '${value.text.length} chars',
                      semanticsLabel: '${value.text.length} characters',
                      style: theme.textTheme.bodySmall,
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FieldNameDialog extends StatefulWidget {
  const _FieldNameDialog({required this.existing});

  final List<String> existing;

  @override
  State<_FieldNameDialog> createState() => _FieldNameDialogState();
}

class _FieldNameDialogState extends State<_FieldNameDialog> {
  final TextEditingController _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (ClipTemplate.isValidName(name)) {
      Navigator.pop(context, name);
    } else {
      setState(
        () => _error = name.isEmpty
            ? 'Enter a name'
            : 'Use up to ${ClipTemplate.maxNameLength} letters, numbers and '
                  'spaces',
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add field'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            hintText: 'name, order number…',
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
        if (widget.existing.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Or use the same field again',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final name in widget.existing)
                ActionChip(
                  label: Text(name),
                  onPressed: () => Navigator.pop(context, name),
                ),
            ],
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Insert')),
    ],
  );
}
