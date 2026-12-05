import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/release/app_release.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _gate(AppRelease? release, {int build = 5}) => MaterialApp(
  home: AppReleaseGate(
    build: build,
    load: () async => release,
    child: const Scaffold(body: Text('앱 화면')),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('빌드 번호가 pubspec.yaml과 같다', () {
    final version = RegExp(
      r'^version:\s*\S+\+(\d+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(int.parse(version.group(1)!), appBuildNumber);
  });

  testWidgets('최신 버전이면 띠가 없다', (tester) async {
    await tester.pumpWidget(
      _gate(const AppRelease(minBuild: 1, latestBuild: 5)),
    );
    await tester.pumpAndSettle();
    expect(find.text('앱 화면'), findsOneWidget);
    expect(find.byKey(const ValueKey('release-update-banner')), findsNothing);
  });

  testWidgets('새 버전이 있으면 업데이트 띠를 닫을 수 있다', (tester) async {
    await tester.pumpWidget(
      _gate(const AppRelease(minBuild: 1, latestBuild: 6)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('release-update-banner')), findsOneWidget);
    expect(find.text('앱 화면'), findsOneWidget);
    await tester.tap(find.byTooltip('닫기'));
    await tester.pump();
    expect(find.byKey(const ValueKey('release-update-banner')), findsNothing);
  });

  testWidgets('최소 빌드보다 낮으면 앱 대신 업데이트 안내', (tester) async {
    await tester.pumpWidget(
      _gate(const AppRelease(minBuild: 6, latestBuild: 6)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('release-forced-update')), findsOneWidget);
    expect(find.text('앱 화면'), findsNothing);
  });

  testWidgets('닫은 공지는 다시 뜨지 않고 새 공지는 뜬다', (tester) async {
    const first = AppRelease(minBuild: 1, latestBuild: 1, notice: '점검 안내');
    await tester.pumpWidget(_gate(first));
    await tester.pumpAndSettle();
    expect(find.text('점검 안내'), findsOneWidget);
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(find.text('점검 안내'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_gate(first));
    await tester.pumpAndSettle();
    expect(find.text('점검 안내'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _gate(const AppRelease(minBuild: 1, latestBuild: 1, notice: '새 공지')),
    );
    await tester.pumpAndSettle();
    expect(find.text('새 공지'), findsOneWidget);
  });

  testWidgets('불러오기가 실패해도 앱은 그대로', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppReleaseGate(
          load: () async => throw Exception('표 없음'),
          child: const Text('앱 화면'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('앱 화면'), findsOneWidget);
  });

  test('서버 값 읽기', () {
    final release = AppRelease.fromJson({
      'min_build': 2,
      'latest_build': 3,
      'notice': '  ',
    });
    expect(
      (release.minBuild, release.latestBuild, release.notice),
      (2, 3, null),
    );
  });
}
