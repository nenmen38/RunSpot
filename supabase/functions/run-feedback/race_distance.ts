const dayMs = 24 * 60 * 60 * 1000;
const weekMs = 7 * dayMs;
const koreanDayOffsetMs = 9 * 60 * 60 * 1000;
const windowWeeks = 6;
export const raceHistoryLimit = 300;

type RaceHistoryRun = {
  ended_at: string;
  distance_m: number;
};

// 거리별 추천은 주간 누적 거리와 여러 주에 걸친 장거리 경험을 함께 봅니다.
const distanceCriteria = [
  { label: "풀 마라톤", weeklyKm: 50, weeks: 5, longKm: 30, longWeeks: 3 },
  { label: "하프 마라톤", weeklyKm: 30, weeks: 4, longKm: 16, longWeeks: 2 },
  { label: "10km", weeklyKm: 16, weeks: 4, longKm: 8, longWeeks: 2 },
  { label: "5km", weeklyKm: 8, weeks: 4, longKm: 4, longWeeks: 2 },
];

export function raceHistoryStart(now: Date): string {
  return new Date(now.getTime() - windowWeeks * weekMs).toISOString();
}

export function raceDistanceSuggestion(
  runs: RaceHistoryRun[],
  now: Date,
): string | undefined {
  if (runs.length >= raceHistoryLimit) return;
  const days = new Set<number>();
  const weeks = Array.from({ length: windowWeeks }, () => ({
    days: new Set<number>(),
    distance: 0,
    longest: 0,
  }));
  for (const run of runs) {
    const endedAt = Date.parse(run.ended_at);
    const age = now.getTime() - endedAt;
    if (!Number.isFinite(age) || age < 0 || age >= windowWeeks * weekMs) {
      continue;
    }
    const day = Math.floor((endedAt + koreanDayOffsetMs) / dayMs);
    const week = weeks[Math.floor(age / weekMs)];
    days.add(day);
    week.days.add(day);
    week.distance += run.distance_m;
    week.longest = Math.max(week.longest, run.distance_m);
  }
  if (days.size < 12 || weeks[0].days.size === 0) return;

  for (const criterion of distanceCriteria) {
    const qualifying = weeks.filter((week) =>
      week.days.size >= 2 && week.distance >= criterion.weeklyKm * 1000
    );
    const longWeeks = qualifying.filter((week) =>
      week.longest >= criterion.longKm * 1000
    ).length;
    if (
      qualifying.length >= criterion.weeks && longWeeks >= criterion.longWeeks
    ) {
      return `도전해 볼 대회 거리 ${criterion.label}\n최근 6주 중 ${qualifying.length}주는 주 ${criterion.weeklyKm}km 이상 달렸고, 그중 ${longWeeks}주에 ${criterion.longKm}km 이상 달린 기록이 있습니다.`;
    }
  }
}
