import 'package:cliply/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// Use as `Scaffold.bottomNavigationBar`. Stays above the keyboard, and lets
/// messages appear above it instead of covering its buttons.
class BottomBar extends StatelessWidget {
  const BottomBar({super.key, required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color ?? Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(),
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Space.readable + 2 * Space.l,
              ),
              // Lets buttons show their press effect above the bar's colour.
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ],
        ),
      ),
    ),
  );
}
