import '../../titles/title_service.dart';

class RunnerRank {
  const RunnerRank(
    this.rank,
    this.name,
    this.badge,
    this.value,
    this.isMe, {
    this.titleBadge,
    this.recordedOn,
  });

  final int rank;
  final String name;
  final String badge;
  final String value;
  final bool isMe;
  final UserBadge? titleBadge;
  final DateTime? recordedOn;
}
