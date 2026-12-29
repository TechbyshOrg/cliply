import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/backup.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/logic/clip_query.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_entry_point.dart';
import 'package:cliply/widgets/cliply_logo.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:cliply/widgets/option_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

final Uri privacyPolicyUrl = Uri.parse(
  'https://www.techbysh.com/cliply/privacy_policy.html',
);

const Map<ThemeMode, String> _themeLabels = {
  ThemeMode.system: 'Follow system',
  ThemeMode.light: 'Light',
  ThemeMode.dark: 'Dark',
};

Future<void> chooseSort(BuildContext context, AppPrefs prefs) async {
  final sort = await chooseOption(
    context,
    title: 'Sort by',
    selected: prefs.sort,
    options: [
      for (final option in SortOption.values)
        SheetOption(option, option.label, switch (option) {
          SortOption.lastUpdated => Icons.schedule_rounded,
          SortOption.titleAsc => Icons.sort_by_alpha_rounded,
          SortOption.charCountDesc => Icons.notes_rounded,
        }),
    ],
  );
  if (sort != null) await prefs.setSort(sort);
}

String countClips(int count) => count == 1 ? '1 clip' : '$count clips';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    required this.prefs,
    required this.platform,
    required this.vault,
  });

  final ClipStore store;
  final AppPrefs prefs;
  final PlatformBridge platform;
  final VaultController vault;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Future<String?> _version = widget.platform.appVersion();
  bool _busy = false;

  Future<void> _exclusive(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final count = widget.store.length;
    final proceed = await confirm(
      context,
      title: 'Export ${countClips(count)}?',
      message:
          'The backup file isn’t encrypted. Anyone who can open it can read '
          'your clips, so choose a private place to keep it.',
      confirmLabel: 'Choose location',
    );
    if (!proceed || !mounted) return;
    final now = DateTime.now();
    final version = await _version;
    if (!mounted) return;
    final result = await guardPlatform(
      context,
      () => widget.platform.exportFile(
        ClipBackup.fileName(now),
        ClipBackup.encode(widget.store.items, now: now, appVersion: version),
      ),
    );
    if (result == ExportResult.saved && mounted) {
      showMessage(context, 'Exported ${countClips(count)}');
    }
  }

  Future<void> _import() async {
    final bytes = await guardPlatform(context, widget.platform.pickFile);
    if (bytes == null || !mounted) return;
    final ImportPlan plan;
    try {
      plan = ClipBackup.plan(bytes, widget.store.items);
    } on BackupException catch (e) {
      await _inform('Can’t import this file', e.message);
      return;
    }

    final details = [
      if (plan.duplicates > 0)
        '${countClips(plan.duplicates)} already saved. Existing copies are kept and '
            'nothing is duplicated.',
      if (plan.unreadable > 0)
        '${countClips(plan.unreadable)} can’t be read and won’t be imported.',
    ].join('\n');
    if (plan.newClips.isEmpty) {
      await _inform(
        'Nothing new to import',
        details.isEmpty ? 'This backup has no clips.' : details,
      );
      return;
    }
    if (!mounted) return;
    final proceed = await confirm(
      context,
      title: 'Import ${countClips(plan.newClips.length)}?',
      message: [
        if (details.isNotEmpty) details,
        'The clips you already have won’t be changed.',
      ].join('\n\n'),
      confirmLabel: 'Import',
    );
    if (!proceed) return;
    try {
      await widget.store.addAll(plan.newClips);
    } catch (_) {
      if (mounted) {
        showError(
          context,
          'Import failed, so nothing was added. Your existing clips are safe.',
        );
      }
      return;
    }
    if (mounted) {
      showMessage(
        context,
        'Imported ${countClips(plan.newClips.length)}',
        duration: const Duration(seconds: 4),
      );
    }
  }

  Future<void> _inform(String title, String message) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  Future<void> _chooseTheme() async {
    final mode = await chooseOption(
      context,
      title: 'Theme',
      selected: widget.prefs.themeMode,
      options: const [
        SheetOption(
          ThemeMode.system,
          'Follow system',
          Icons.brightness_auto_outlined,
        ),
        SheetOption(ThemeMode.light, 'Light', Icons.light_mode_outlined),
        SheetOption(ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
      ],
    );
    if (mode != null) await widget.prefs.setThemeMode(mode);
  }

  Future<void> _chooseLayout() async {
    final grid = await chooseOption(
      context,
      title: 'Layout',
      selected: widget.prefs.isGrid,
      options: const [
        SheetOption(false, 'List', Icons.view_agenda_outlined),
        SheetOption(true, 'Grid', Icons.grid_view_rounded),
      ],
    );
    if (grid != null) await widget.prefs.setGrid(grid);
  }

  @override
  Widget build(BuildContext context) {
    final (store, prefs) = (widget.store, widget.prefs);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Space.readable),
            child: ListenableBuilder(
              listenable: Listenable.merge([store, prefs]),
              builder: (context, _) => ListView(
                children: [
                  const _Heading('Private Vault'),
                  ListTile(
                    leading: const Icon(Icons.lock_outline_rounded),
                    title: const Text('Private Vault'),
                    subtitle: const Text(
                      'Encrypted logins, Wi-Fi details and private text',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => openVault(context, widget.vault),
                  ),
                  SwitchListTile(
                    secondary: const Icon(Icons.visibility_outlined),
                    title: const Text('Show on home screen'),
                    subtitle: const Text('Lock button at the top'),
                    value: prefs.showVault,
                    onChanged: prefs.setShowVault,
                  ),
                  const _Heading('Appearance'),
                  ListTile(
                    leading: const Icon(Icons.contrast_rounded),
                    title: const Text('Theme'),
                    subtitle: Text(_themeLabels[prefs.themeMode]!),
                    onTap: _chooseTheme,
                  ),
                  ListTile(
                    leading: const Icon(Icons.grid_view_rounded),
                    title: const Text('Layout'),
                    subtitle: Text(prefs.isGrid ? 'Grid' : 'List'),
                    onTap: _chooseLayout,
                  ),
                  ListTile(
                    leading: const Icon(Icons.swap_vert_rounded),
                    title: const Text('Sorting'),
                    subtitle: Text(prefs.sort.label),
                    onTap: () => chooseSort(context, prefs),
                  ),
                  const _Heading('Data and backup'),
                  ListTile(
                    leading: const Icon(Icons.file_upload_outlined),
                    title: const Text('Export clips'),
                    subtitle: Text(
                      store.isEmpty
                          ? 'Nothing to export yet'
                          : 'Save ${countClips(store.length)} to a file',
                    ),
                    enabled: !_busy && !store.isEmpty,
                    onTap: () => _exclusive(_export),
                  ),
                  ListTile(
                    leading: const Icon(Icons.file_download_outlined),
                    title: const Text('Import clips'),
                    subtitle: const Text('Add clips from a Cliply backup file'),
                    enabled: !_busy,
                    onTap: () => _exclusive(_import),
                  ),
                  if (defaultTargetPlatform == TargetPlatform.android)
                    Padding(
                      // In line with the text of the rows above.
                      padding: const EdgeInsets.fromLTRB(
                        56,
                        Space.xs,
                        Space.xl,
                        Space.m,
                      ),
                      child: Text(
                        'Your clips are stored on this device. If Android '
                        'backup is on, it also includes saved clips and '
                        'settings, but not unfinished drafts or Private '
                        'Vault. Export and import leave the vault out too; it '
                        'has its own encrypted backup.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  const _Heading('About'),
                  FutureBuilder(
                    future: _version,
                    builder: (context, snapshot) => Column(
                      children: [
                        ListTile(
                          leading: const SizedBox(
                            width: 24,
                            child: Center(child: CliplyLogo(height: 26)),
                          ),
                          title: const Text('Cliply'),
                          subtitle: Text('Version ${snapshot.data ?? '–'}'),
                        ),
                        ListTile(
                          leading: const Icon(Icons.shield_outlined),
                          title: const Text('Privacy policy'),
                          trailing: const Icon(
                            Icons.open_in_new_rounded,
                            size: 18,
                          ),
                          onTap: () => guardPlatform(
                            context,
                            () => widget.platform.openLink(privacyPolicyUrl),
                          ),
                        ),
                        ListTile(
                          leading: const Icon(Icons.article_outlined),
                          title: const Text('Open-source licences'),
                          onTap: () => showLicensePage(
                            context: context,
                            applicationName: 'Cliply',
                            applicationVersion: snapshot.data,
                            applicationIcon: const Padding(
                              padding: EdgeInsets.all(Space.s),
                              child: CliplyLogo(height: 48),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.l),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, 20, Space.l, Space.xs),
        child: Text(
          text,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
