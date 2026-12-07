import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:runquest/shared/theme/app_colors.dart';

import '../models/board_post.dart';

/// 게시판 사진을 표시하고 현재 권한으로 읽을 수 없으면 빈 칸을 보여줍니다.
class BoardPhoto extends StatefulWidget {
  const BoardPhoto({
    this.path,
    this.load,
    this.bytes,
    this.size,
    this.aspectRatio,
    super.key,
  });

  final String? path;
  final BoardImageLoader? load;
  final Uint8List? bytes;
  final double? size;
  final double? aspectRatio;

  @override
  State<BoardPhoto> createState() => _BoardPhotoState();
}

class _BoardPhotoState extends State<BoardPhoto> {
  late Future<Uint8List>? _download = _load();

  Future<Uint8List>? _load() {
    final path = widget.path;
    if (widget.bytes != null || path == null) return null;
    return widget.load?.call(path);
  }

  @override
  void didUpdateWidget(covariant BoardPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.load != widget.load ||
        oldWidget.bytes != widget.bytes) {
      _download = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget placeholder(IconData icon) => ColoredBox(
      color: AppColors.line,
      child: Center(child: Icon(icon, color: AppColors.gray)),
    );
    Widget photo(Uint8List bytes) => Image.memory(
      bytes,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => placeholder(Icons.broken_image_outlined),
    );

    final bytes = widget.bytes;
    final image = bytes != null
        ? photo(bytes)
        : FutureBuilder<Uint8List>(
            future: _download,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return placeholder(Icons.image_outlined);
              }
              final data = snapshot.data;
              return data == null
                  ? placeholder(Icons.broken_image_outlined)
                  : photo(data);
            },
          );
    final size = widget.size;
    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(size == null ? 14 : 10),
      child: image,
    );
    if (size != null) return SizedBox.square(dimension: size, child: clipped);
    return AspectRatio(
      aspectRatio: widget.aspectRatio ?? 4 / 3,
      child: clipped,
    );
  }
}
