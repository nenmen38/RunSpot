import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:xml/xml.dart';

import '../run_history/models/run_route.dart';
import 'run_file_codec.dart';

class GpxImport {
  const GpxImport({
    required this.name,
    required this.route,
    required this.distanceMeters,
    this.record,
  });

  final String name;
  final RunRoute route;
  final int distanceMeters;
  final Map<String, dynamic>? record;

  static GpxImport parse(String source) {
    RunFileCodec.checkSize(source);
    if (RegExp(r'<!DOCTYPE|<!ENTITY', caseSensitive: false).hasMatch(source)) {
      throw const FormatException('지원하지 않는 GPX 파일입니다.');
    }
    final XmlElement root;
    try {
      root = XmlDocument.parse(source).rootElement;
    } on XmlException {
      throw const FormatException('GPX 파일 형식을 확인해 주세요.');
    }
    if (root.name.local != 'gpx' ||
        !['1.0', '1.1'].contains(root.getAttribute('version'))) {
      throw const FormatException('GPX 1.0 또는 1.1 파일을 선택해 주세요.');
    }

    Iterable<XmlElement> children(XmlElement element, String name) =>
        element.childElements.where(
          (child) =>
              child.name.local == name &&
              child.namespaceUri == root.namespaceUri,
        );

    final tracks = children(root, 'trk').toList();
    final routes = children(root, 'rte').toList();
    if (tracks.length + routes.length != 1) {
      throw const FormatException('트랙이나 경로 하나가 담긴 GPX를 선택해 주세요.');
    }

    final path = [...tracks, ...routes].single;
    final name = children(path, 'name').firstOrNull?.innerText.trim();
    final groups = tracks.isNotEmpty
        ? children(path, 'trkseg').map((segment) => children(segment, 'trkpt'))
        : [children(path, 'rtept')];
    final segments = <List<LatLng>>[];
    DateTime? start;
    DateTime? lastTime;
    var duration = Duration.zero;
    var completeTimes = tracks.isNotEmpty;
    var count = 0;
    var meters = 0.0;
    for (final group in groups) {
      final points = <LatLng>[];
      DateTime? segmentStart;
      DateTime? segmentEnd;
      for (final element in group) {
        if (++count > 10000) {
          throw const FormatException('경로 좌표는 1만 개까지 가져올 수 있어요.');
        }
        final lat = double.tryParse(element.getAttribute('lat') ?? '');
        final lon = double.tryParse(element.getAttribute('lon') ?? '');
        if (lat == null ||
            lon == null ||
            !lat.isFinite ||
            !lon.isFinite ||
            lat.abs() > 90 ||
            lon.abs() > 180) {
          throw const FormatException('GPX 경로 좌표가 올바르지 않습니다.');
        }
        if (points.isNotEmpty) {
          final from = points.last;
          meters += Geolocator.distanceBetween(
            from.latitude,
            from.longitude,
            lat,
            lon,
          );
        }
        points.add(LatLng(lat, lon));

        final stamp = children(element, 'time').firstOrNull?.innerText.trim();
        final time =
            stamp == null || !RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(stamp)
            ? null
            : DateTime.tryParse(stamp)?.toUtc();
        if (time == null || (lastTime != null && time.isBefore(lastTime))) {
          completeTimes = false;
        }
        if (time != null) {
          start ??= time;
          segmentStart ??= time;
          segmentEnd = lastTime = time;
        }
      }
      if (points.isEmpty) continue;
      segments.add(points);
      if (segmentStart != null && segmentEnd != null) {
        duration += segmentEnd.difference(segmentStart);
      }
    }
    final distance = meters.round();
    if (count < 2 || distance < 1 || distance > 500000) {
      throw const FormatException('1m~500km의 유효한 GPX 경로를 선택해 주세요.');
    }
    final route = RunRoute(segments);
    final end = lastTime;
    final record =
        completeTimes &&
            start != null &&
            end != null &&
            duration.inSeconds > 0 &&
            end.difference(start) <= const Duration(days: 7)
        ? RunFileCodec.filePayload(
            start: start,
            end: end,
            seconds: duration.inSeconds,
            distance: distance,
            route: route,
          )
        : null;
    return GpxImport(
      name: name == null || name.isEmpty
          ? '가져온 GPX 코스'
          : String.fromCharCodes(name.runes.take(30)),
      route: route,
      distanceMeters: distance,
      record: record,
    );
  }

  String get courseKey => RunFileCodec.fingerprint(jsonEncode(route.toJson()));
}
