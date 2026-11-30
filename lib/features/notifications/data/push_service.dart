import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 푸시 데이터는 화면 이동 힌트로만 사용하며 실제 조회 권한은 서버에서 확인합니다.
class PushDestination {
  const PushDestination(this.kind, this.targetId, this.recipientId);
  final String kind;
  final String targetId;
  final String recipientId;

  static PushDestination? parse(Map<String, dynamic> data, String? owner) {
    final kind = data['kind'];
    final target = data['target_id'];
    if (owner == null ||
        data['recipient_id'] != owner ||
        ![
          'friend_request',
          'group_invite',
          'board_comment',
          'friend_message',
          'room_message',
          'board_like',
          'crew_invite',
          'comeback',
        ].contains(kind) ||
        target is! String ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(target)) {
      return null;
    }
    return PushDestination(kind as String, target, owner);
  }
}

class PushService with WidgetsBindingObserver {
  PushService._();
  static final instance = PushService._();
  final destinations = StreamController<PushDestination>.broadcast();
  final messages = StreamController<PushDestination>.broadcast();
  PushDestination? pending;
  Future<void> _work = Future.value();
  bool _started = false;
  bool _foreground = true;
  Timer? _retry;
  int _failures = 0;
  bool _suspended = false;
  SupabaseClient get _client => Supabase.instance.client;
  bool get supported =>
      !kIsWeb &&
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform);

  void start() {
    if (_started || !supported) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    FirebaseMessaging.onMessageOpenedApp.listen(_open);
    FirebaseMessaging.onMessage.listen((message) {
      final destination = PushDestination.parse(
        message.data,
        _client.auth.currentUser?.id,
      );
      if (destination != null) messages.add(destination);
    });
    FirebaseMessaging.instance.onTokenRefresh.listen((_) => syncQuietly());
    _client.auth.onAuthStateChange.listen((state) {
      if (state.session == null) {
        _clearRetry();
        pending = null;
        _work = _work
            .then((_) => FirebaseMessaging.instance.deleteToken())
            .catchError((_) {});
      } else {
        syncQuietly();
      }
    });
    unawaited(
      FirebaseMessaging.instance
          .getInitialMessage()
          .then((message) {
            if (message != null) _open(message);
          })
          .catchError((_) {}),
    );
    syncQuietly();
  }

  void _open(RemoteMessage message) {
    final destination = PushDestination.parse(
      message.data,
      _client.auth.currentUser?.id,
    );
    if (destination == null) return;
    pending = destination;
    destinations.add(destination);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      syncQuietly();
    } else {
      _retry?.cancel();
    }
  }

  void syncQuietly() {
    _retry?.cancel();
    unawaited(sync().catchError((_) => _scheduleRetry()));
  }

  void _scheduleRetry() {
    if (!_foreground || _suspended || _client.auth.currentSession == null) {
      return;
    }
    if (_retry?.isActive ?? false) return;
    const delays = [30, 60, 120, 240, 300];
    final delay = delays[_failures.clamp(0, delays.length - 1)];
    _failures++;
    _retry = Timer(Duration(seconds: delay), syncQuietly);
  }

  void _clearRetry() {
    _retry?.cancel();
    _failures = 0;
  }

  /// 권한 요청은 설정 화면에서 사용자가 알림 켜기를 선택했을 때만 실행합니다.
  /// 휴대폰(기기) 설정에서 이 앱의 알림이 켜져 있는지 확인합니다. 지원하지 않는 기기는 켜진 것으로 봅니다.
  Future<bool> notificationsAllowed() async {
    if (!supported) return true;
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  Future<void> sync({bool requestPermission = false}) {
    final owner = _client.auth.currentUser?.id;
    final session = _client.auth.currentSession;
    if (!supported || owner == null || session == null || _suspended) {
      return Future.value();
    }
    final operation = _work.then((_) async {
      if (_suspended ||
          _client.auth.currentSession?.accessToken != session.accessToken) {
        return;
      }
      final messaging = FirebaseMessaging.instance;
      final settings = requestPermission
          ? await messaging.requestPermission()
          : await messaging.getNotificationSettings();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        await _client
            .rpc('unregister_push_device')
            .setHeader('Authorization', 'Bearer ${session.accessToken}');
        _clearRetry();
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          await messaging.getAPNSToken() == null) {
        // 권한 허용 직후 APNs 토큰이 늦게 도착하면 권한 요청 없이 다시 등록합니다.
        if (_client.auth.currentSession?.accessToken == session.accessToken) {
          _scheduleRetry();
        }
        return;
      }
      final token = await messaging.getToken();
      if (token == null ||
          _suspended ||
          _client.auth.currentSession?.accessToken != session.accessToken) {
        return;
      }
      await _client
          .rpc(
            'register_push_device',
            params: {
              'requested_token': token,
              'requested_platform': defaultTargetPlatform == TargetPlatform.iOS
                  ? 'ios'
                  : 'android',
            },
          )
          .setHeader('Authorization', 'Bearer ${session.accessToken}');
      _clearRetry();
    });
    _work = operation.catchError((_) {});
    return operation;
  }

  /// 현재 기기의 로그인을 종료합니다. 알림 등록 해제가 실패해도 로그아웃을 진행합니다.
  Future<void> signOut() async {
    if (_suspended) return;
    final auth = _client.auth;
    final session = auth.currentSession;
    if (session == null) return;
    _suspended = true;
    _clearRetry();
    try {
      if (supported) {
        // 늦은 등록이 끝나면 로그아웃을 요청한 세션의 푸시 연결만 해제합니다.
        final detach = _work.then((_) async {
          await _client
              .rpc('unregister_push_device')
              .setHeader('Authorization', 'Bearer ${session.accessToken}');
        });
        _work = detach.catchError((_) {});
        // 서버 해제가 실패하면 세션 종료와 로그인 종료 이벤트의 토큰 삭제가 이어집니다.
        await _work.timeout(const Duration(seconds: 5), onTimeout: () {});
      }
      if (auth.currentUser?.id != session.user.id) return;
      try {
        await auth.signOut(scope: SignOutScope.local);
      } on AuthException {
        // SDK가 기기 세션을 먼저 지웁니다. 그 뒤의 서버 통신 실패는 기기 로그아웃을 되돌리지 않습니다.
        if (auth.currentSession != null) rethrow;
      }
    } finally {
      _suspended = false;
      syncQuietly();
    }
  }
}
