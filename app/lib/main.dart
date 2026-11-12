import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'screens/app_shell.dart';
import 'splash/splash_gate.dart';
import 'theme/cb_theme.dart';
import 'widgets/incoming_text_banner.dart';

void main() {
  _registerFontLicenses();
  runApp(const ProviderScope(child: ClipBridgeApp()));
}

/// The bundled fonts are OFL; list them on the licences page.
void _registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (family, file) in [
      ('Silkscreen', 'OFL-Silkscreen.txt'),
      ('JetBrains Mono', 'OFL-JetBrainsMono.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([family], await rootBundle.loadString('assets/fonts/$file'));
    }
  });
}

class ClipBridgeApp extends StatelessWidget {
  const ClipBridgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ClipBridge',
      theme: CbTheme.light(),
      darkTheme: CbTheme.dark(),
      home: const IncomingTextHost(child: SplashGate(child: AppShell())),
    );
  }
}
