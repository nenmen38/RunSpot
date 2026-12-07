import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/app/secure_session_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const url = 'https://runspot-test.example.com';
  const legacyKey = 'sb-runspot-test-auth-token';

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({legacyKey: '이전 세션'});
  });

  test('기존 로그인 세션을 보안 저장소로 옮기고 삭제한다', () async {
    final storage = SecureSessionStorage(url);
    await storage.initialize();
    expect(await storage.accessToken(), '이전 세션');
    expect((await SharedPreferences.getInstance()).getString(legacyKey), null);
    await storage.persistSession('갱신 세션');
    expect(await SecureSessionStorage(url).accessToken(), '갱신 세션');
    await storage.removePersistedSession();
    expect(await storage.hasAccessToken(), isFalse);
  });

  test('이전 세션이 남아 있어도 보안 저장소의 최신 세션을 유지한다', () async {
    final storage = SecureSessionStorage(url);
    await storage.persistSession('갱신 세션');
    await storage.initialize();
    expect(await storage.accessToken(), '갱신 세션');
    expect((await SharedPreferences.getInstance()).getString(legacyKey), null);
  });
}
