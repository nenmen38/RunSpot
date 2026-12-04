import 'package:flutter/material.dart';

/// 아래로 당기면 [builder]가 만든 화면을 처음부터 다시 만들어, 그 안의 카드들이
/// 저마다 자료를 새로 불러오게 합니다. [onRefresh]로 함께 새로 고칠 것(예: 지갑)도 넘길 수 있습니다.
class PullToReload extends StatefulWidget {
  const PullToReload({required this.builder, this.onRefresh, super.key});

  final WidgetBuilder builder;
  final Future<void> Function()? onRefresh;

  @override
  State<PullToReload> createState() => _PullToReloadState();
}

class _PullToReloadState extends State<PullToReload> {
  int _generation = 0;

  Future<void> _refresh() async {
    setState(() => _generation++);
    try {
      await widget.onRefresh?.call();
    } catch (_) {
      // 새로 고침 실패는 각 카드가 자기 오류 안내로 보여 줍니다.
    }
    // 당김 표시가 너무 빨리 사라지지 않게 잠깐 보여 줍니다.
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _refresh,
    child: KeyedSubtree(
      key: ValueKey(_generation),
      child: Builder(builder: widget.builder),
    ),
  );
}
