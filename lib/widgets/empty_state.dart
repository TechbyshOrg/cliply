import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/widgets/cliply_logo.dart';
import 'package:flutter/material.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    this.icon,
    required this.title,
    required this.description,
    this.actions = const [],
  });

  /// Null shows the Cliply mark.
  final IconData? icon;
  final String title;
  final String description;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      // Scrolls on screens too short for it, such as a phone on its side.
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The brand mark only greets an empty app; elsewhere a plain icon
              // says what is missing.
              if (icon == null)
                const CliplyLogo(height: 64)
              else
                Icon(icon, size: 36, color: theme.colorScheme.outline),
              const SizedBox(height: Space.l),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (actions.isNotEmpty) const SizedBox(height: 24),
              for (final action in actions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SizedBox(width: 260, child: action),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
