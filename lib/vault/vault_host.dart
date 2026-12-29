import 'package:cliply/vault/backup_pages.dart';
import 'package:cliply/vault/item_editor_page.dart';
import 'package:cliply/vault/list_page.dart';
import 'package:cliply/vault/locked_pages.dart';
import 'package:cliply/vault/move_page.dart';
import 'package:cliply/vault/setup_pages.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:flutter/material.dart';

/// The single page through which every vault screen is shown.
///
/// Vault pages, sheets, dialogs and messages live in a navigator of their own.
/// When the vault locks, that navigator is replaced as a whole in one frame:
/// there is no closing animation that keeps a secret on screen.
class VaultHost extends StatefulWidget {
  const VaultHost(this.vault, {super.key});
  final VaultController vault;

  @override
  State<VaultHost> createState() => _VaultHostState();
}

class _VaultHostState extends State<VaultHost> {
  GlobalKey<NavigatorState> _navigator = GlobalKey();
  int? _session;

  VaultController get _vault => widget.vault;

  void _onBack() {
    final navigator = _navigator.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.maybePop();
    } else {
      _vault.close();
    }
  }

  List<Widget> _pages() => switch (_vault.phase) {
    VaultPhase.loading || VaultPhase.closing => const [Scaffold()],
    VaultPhase.none => [
      IntroPage(_vault),
      if (_vault.restoring != null) RestorePage(_vault),
    ],
    VaultPhase.locked => [
      LockedPage(_vault),
      if (_vault.restoring == RestoreMode.replace) RestorePage(_vault),
    ],
    VaultPhase.broken => [
      BrokenPage(_vault),
      if (_vault.restoring != null) RestorePage(_vault),
    ],
    VaultPhase.open => [
      VaultListPage(_vault),
      if (_vault.restoring == RestoreMode.merge)
        RestorePage(_vault)
      else if (_vault.pendingImport != null)
        MoveClipPage(_vault)
      else if (_vault.draft case final draft?)
        ItemEditorPage(_vault, type: draft.type, draft: draft)
      else if (_vault.pasteIntoNew)
        ItemEditorPage(_vault, type: VaultType.text, paste: true),
      if (_vault.setupPassword != null && _vault.status.biometricKind != null)
        BiometricOfferPage(_vault),
    ],
  };

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _onBack();
    },
    child: ListenableBuilder(
      listenable: _vault,
      builder: (context, _) {
        if (_session != _vault.session) {
          _session = _vault.session;
          _navigator = GlobalKey();
        }
        return ScaffoldMessenger(
          key: ValueKey(_session),
          child: Navigator(
            key: _navigator,
            onGenerateInitialRoutes: (_, _) => [
              for (final page in _pages())
                MaterialPageRoute<void>(builder: (_) => page),
            ],
            onGenerateRoute: (_) => null,
          ),
        );
      },
    ),
  );
}
