import 'package:cliply/data/clip_store.dart';
import 'package:cliply/widgets/empty_state.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

/// Shown when the clip database cannot be opened. Never deletes anything on its
/// own; recovery is an explicit choice and keeps a copy of the original file.
class StorageErrorPage extends StatefulWidget {
  const StorageErrorPage({
    super.key,
    required this.directory,
    required this.onOpened,
  });

  final String? directory;
  final ValueChanged<ClipStore> onOpened;

  @override
  State<StorageErrorPage> createState() => _StorageErrorPageState();
}

class _StorageErrorPageState extends State<StorageErrorPage> {
  bool _busy = false;

  Future<void> _attempt(
    Future<ClipStore> Function(String directory) open,
    String failure,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final directory =
          widget.directory ?? (await getApplicationDocumentsDirectory()).path;
      Hive.init(directory);
      final store = await open(directory);
      if (mounted) widget.onOpened(store);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, failure);
    }
  }

  Future<void> _recover() async {
    final confirmed = await confirm(
      context,
      title: 'Recover readable clips?',
      message:
          'Cliply will first keep a copy of the damaged file on this device, '
          'then open every clip it can still read. Some recent clips may be '
          'missing.',
      confirmLabel: 'Recover',
    );
    if (!confirmed) return;
    await _attempt(
      ClipStore.recover,
      'Recovery didn’t work. Your original file hasn’t been removed.',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          child: EmptyState(
            icon: Icons.folder_off_outlined,
            title: 'Your clips couldn’t be opened',
            description:
                'Nothing has been deleted. This can happen when storage is full '
                'or the app was closed while saving.',
            actions: [
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _attempt(
                        (directory) => ClipStore.open(path: directory),
                        'Still couldn’t open your clips.',
                      ),
                child: const Text('Try again'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : _recover,
                child: const Text('Recover readable clips'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
