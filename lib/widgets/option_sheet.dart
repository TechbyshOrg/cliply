import 'package:flutter/material.dart';

class SheetOption<T> {
  const SheetOption(this.value, this.label, this.icon);
  final T value;
  final String label;
  final IconData icon;
}

/// A single-choice bottom sheet. Returns null if dismissed.
Future<T?> chooseOption<T>(
  BuildContext context, {
  required String title,
  required T selected,
  required List<SheetOption<T>> options,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
            for (final option in options)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                selected: option.value == selected,
                leading: Icon(option.icon),
                title: Text(option.label),
                trailing: option.value == selected
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(context, option.value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  },
);
