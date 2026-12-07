import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage(String url)
    : _legacyKey = 'sb-${Uri.parse(url).host.split('.').first}-auth-token',
      _key = 'supabase-session:${Uri.parse(url).origin}';

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  final String _legacyKey;
  final String _key;

  @override
  Future<void> initialize() async {
    final preferences = await SharedPreferences.getInstance();
    final previous = preferences.getString(_legacyKey);
    if (previous == null) return;
    // 보안 저장소에 기록한 뒤에만 기존 세션을 지웁니다.
    if (await accessToken() == null) await persistSession(previous);
    if (!await preferences.remove(_legacyKey)) {
      throw StateError('이전 로그인 세션을 정리할 수 없습니다.');
    }
  }

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);
}
