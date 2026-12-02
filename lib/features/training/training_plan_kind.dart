import 'package:flutter/material.dart';

enum TrainingPlanKind {
  habit('habit', '러닝 습관 만들기', '10~25분 걷기·달리기', Icons.directions_walk),
  fiveK('5k', '5km 준비', '2km부터 5km까지', Icons.directions_run),
  tenK('10k', '10km 준비', '5km부터 10km까지', Icons.route_outlined);

  const TrainingPlanKind(this.id, this.title, this.subtitle, this.icon);

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  int habitMinutes(int week) => 10 + week * 5;

  int distanceKilometers(int week) => switch (this) {
    habit => 0,
    fiveK => [2, 3, 4, 5][week],
    tenK => [5, 6, 8, 10][week],
  };

  String targetForWeek(int week) => switch (this) {
    habit => '${habitMinutes(week)}분 걷기·달리기',
    fiveK => '${distanceKilometers(week)}km 편안하게',
    tenK => '${distanceKilometers(week)}km 편안하게',
  };
}
