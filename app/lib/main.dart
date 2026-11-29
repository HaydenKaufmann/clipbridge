import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'live_activity/transfer_activity.dart';

import 'crypto/fresh_install.dart';
import 'screens/app_root.dart';
import 'state/theme_controller.dart';
import 'splash/splash_gate.dart';
import 'theme/cb_theme.dart';
import 'widgets/incoming_text_banner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _registerFontLicenses();
  try {
    await clearKeychainIfFreshInstall();
  } on Object catch (e) {
    debugPrint('Couldn\'t check for a fresh install: $e');
  }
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

class ClipBridgeApp extends ConsumerWidget {
  const ClipBridgeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spec = ref.watch(appThemeProvider);
    // Sends show in the Dynamic Island while they run.
    ref.watch(transferActivityProvider);
    return MaterialApp(
      title: 'ClipBridge',
      theme: CbTheme.build(spec, Brightness.light),
      darkTheme: CbTheme.build(spec, Brightness.dark),
      themeMode: CbTheme.modeOf(spec),
      home: const IncomingTextHost(child: SplashGate(child: AppRoot())),
    );
  }
}
