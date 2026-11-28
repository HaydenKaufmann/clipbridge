import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Set on the first launch of an install, so later launches aren't mistaken for one.
const installMarkerKey = 'installed_v1';

/// iOS keeps an app's Keychain items after the app is deleted, but not its
/// settings. So no settings at all means a fresh install (or a reinstall):
/// clear what an earlier install left in the Keychain (its key pair, dongle
/// pairings, database key and AI keys), so the app starts unpaired and with
/// nothing saved. Returns whether it cleared. An update keeps its settings,
/// so it's never touched.
Future<bool> clearKeychainIfFreshInstall({
  FlutterSecureStorage storage = const FlutterSecureStorage(),
}) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getKeys().isNotEmpty) return false;
  await storage.deleteAll();
  await storage.deleteAll(
    iOptions: const IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  await prefs.setBool(installMarkerKey, true);
  return true;
}
