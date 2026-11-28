import 'package:clipbridge/crypto/fresh_install.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();

  test('a fresh install clears what an earlier install left in the Keychain', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'paired_device:x': 'k', 'ai_key_claude': 'sk'});
    expect(await clearKeychainIfFreshInstall(), isTrue);
    expect(await storage.readAll(), isEmpty);
    expect((await SharedPreferences.getInstance()).getBool(installMarkerKey), isTrue);
    // The next launch isn't a fresh install.
    FlutterSecureStorage.setMockInitialValues({'paired_device:x': 'k'});
    expect(await clearKeychainIfFreshInstall(), isFalse);
    expect(await storage.read(key: 'paired_device:x'), 'k');
  });

  test('an update, with settings from before, keeps the Keychain', () async {
    SharedPreferences.setMockInitialValues({'walkthrough_seen_v1': true});
    FlutterSecureStorage.setMockInitialValues({'paired_device:x': 'k'});
    expect(await clearKeychainIfFreshInstall(), isFalse);
    expect(await storage.read(key: 'paired_device:x'), 'k');
  });
}
