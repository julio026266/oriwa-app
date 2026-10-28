import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'config.dart';

/// Asks "Close Oriwa?" before the back button leaves the app.
class ExitGuard extends StatelessWidget {
  const ExitGuard({super.key, required this.child, this.appName = 'Oriwa'});
  final Widget child;
  final String appName;

  static Future<bool> confirm(BuildContext context, String appName) async =>
      await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
            title: Text('Close $appName?'),
            content: const Text('Do you really want to close the app?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
              FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand),
                  onPressed: () => Navigator.pop(ctx, true), child: const Text('Close')),
            ],
          )) ??
      false;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (await confirm(context, appName)) SystemNavigator.pop();
        },
        child: child,
      );
}
