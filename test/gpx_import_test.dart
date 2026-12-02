import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/run_transfer/gpx_import.dart';

String gpx(String body) =>
    '<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">$body</gpx>';

String point(double lat, [String? time]) =>
    '<trkpt lat="$lat" lon="127">${time == null ? '' : '<time>$time</time>'}</trkpt>';

void main() {
  test('시각이 있는 GPX는 구간 사이 시간과 거리를 합산하지 않습니다', () {
    final source = gpx('''
      <trk><name>공원 한 바퀴</name>
        <trkseg>${point(37, '2026-12-02T10:00:00+09:00')}${point(37.001, '2026-12-02T10:01:00+09:00')}</trkseg>
        <trkseg>${point(38, '2026-12-02T10:10:00+09:00')}${point(38.001, '2026-12-02T10:11:00+09:00')}</trkseg>
      </trk>''');
    final parsed = GpxImport.parse(source);
    expect(parsed.name, '공원 한 바퀴');
    expect(parsed.distanceMeters, inInclusiveRange(220, 224));
    expect(parsed.route.segments.map((s) => s.length), [2, 2]);
    expect(parsed.record?['started_at'], '2026-12-02T01:00:00.000Z');
    expect(parsed.record?['duration_sec'], 120);
    expect(
      GpxImport.parse(source.replaceAll('공원 한 바퀴', '다른 이름')).record,
      parsed.record,
    );
  });

  test('경로 또는 시각이 없는 트랙은 코스로만 가져옵니다', () {
    final track = gpx(
      '<trk><trkseg>${point(37)}${point(37.001)}</trkseg></trk>',
    );
    final route = gpx(
      '<rte><rtept lat="37" lon="127"/><rtept lat="37.001" lon="127"/></rte>',
    );
    expect(GpxImport.parse(track).record, isNull);
    expect(GpxImport.parse(route).record, isNull);
    expect(GpxImport.parse(track).courseKey, GpxImport.parse(route).courseKey);
  });

  test('외부 엔티티와 범위를 벗어난 좌표는 거부합니다', () {
    expect(
      () => GpxImport.parse('<!DOCTYPE gpx [<!ENTITY x "test">]>${gpx('')}'),
      throwsFormatException,
    );
    expect(
      () => GpxImport.parse(
        gpx('<trk><trkseg>${point(91)}${point(37)}</trkseg></trk>'),
      ),
      throwsFormatException,
    );
  });
}
