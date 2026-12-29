import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_host.dart';
import 'package:flutter/widgets.dart';

export 'package:cliply/vault/vault_controller.dart'
    show VaultController, VaultImport;

/// The only way into the vault from the rest of the app.
Future<void> openVault(
  BuildContext context,
  VaultController vault, {
  VaultImport? import,
  bool pasteIntoNew = false,
}) => vault.show(
  context,
  page: (_) => VaultHost(vault),
  import: import,
  pasteIntoNew: pasteIntoNew,
);
