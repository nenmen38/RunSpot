#!/usr/bin/env bash
# 격리된 빈 PostgreSQL 16에 모든 마이그레이션과 SQL 테스트를 순서대로 적용합니다.
# 실제 Supabase 서버에는 절대 실행하지 않습니다. 인증·실시간·저장소 대역을 만들고 DB를 새로 만듭니다.
# PostgreSQL 16 실행 파일 경로를 RUNSPOT_PG_BIN으로 지정할 수 있습니다.
set -euo pipefail
cd "$(dirname "$0")/.."
pg_bin="${RUNSPOT_PG_BIN:-$(pg_config --bindir)}"
if [[ "$("$pg_bin/postgres" --version)" != *" 16."* ]]; then
  echo 'PostgreSQL 16의 bin 경로를 RUNSPOT_PG_BIN에 지정해 주세요.' >&2
  exit 1
fi

work="$(mktemp -d /tmp/runspot-sql.XXXXXX)"
cleanup() {
  "$pg_bin/pg_ctl" -D "$work/data" -m fast stop >/dev/null 2>&1 || true
  rm -rf -- "$work"
}
trap cleanup EXIT
unset PGHOSTADDR PGSERVICE PGSERVICEFILE PGOPTIONS
export PGHOST="$work" PGPORT=5432 PGUSER=runspot_test PGPASSWORD=''
export PGOPTIONS='--client-min-messages=warning'
export LC_ALL=C

# 외부 접속이 없는 전용 소켓과 새 데이터 디렉터리에서만 검증합니다.
"$pg_bin/initdb" -D "$work/data" -U runspot_test -A trust --no-locale -E UTF8 >/dev/null
"$pg_bin/pg_ctl" -D "$work/data" -l "$work/postgres.log" \
  -o "-c listen_addresses= -c unix_socket_directories=$work" -w start >/dev/null
"$pg_bin/createdb" --maintenance-db=postgres runspot_test

args=(-f supabase/tests/local_auth_stub.sql)
for migration in supabase/migrations/*.sql; do
  case "$migration" in
    *20261006000100_*) args+=(-f supabase/tests/local_realtime_stub.sql) ;;
    *20261027000100_*) args+=(-f supabase/tests/local_storage_stub.sql) ;;
    *20261029092427_*)
      # http·pg_cron 확장은 Supabase에만 있으므로 확장 생성 줄을 빼고 대역을 먼저 적용합니다.
      args+=(-f supabase/tests/local_http_cron_stub.sql)
      sed -E '/^create extension if not exists (http|pg_cron)/d' "$migration" > "$work/$(basename "$migration")"
      args+=(-f "$work/$(basename "$migration")")
      continue ;;
  esac
  args+=(-f "$migration")
done
for test in community_policy_consent report_evidence_retention audit_log_retention test_registration registration security live_runner_map run_history friends run_routes \
  running_conditions environment_shared_budget email_verification optional_phone_verification run_feedback \
  run_temperature run_analysis run_rewards run_statistics ranking_categories run_location_preferences blocks achievements_and_review \
  group_running run_splits segment_integrity review_pending_rewards sustained_speed_review app_usability \
  board board_engagement board_notifications board_replies_search board_comment_likes board_news_feed board_safety board_user_interactions marathon_catalog monetization group_invite_notifications account_deletion push_delivery_and_photo_cleanup coins_and_frames crew_aura crews group_quick_start board_crew_promo friend_chat_and_invite_start friend_chat_read_receipts friend_chat_live friend_chat_attachments community_moderation account_reports runner_experience personal_records titles_and_cosmetics group_chat_rooms group_chat_photos remove_aura_effects push_all_notifications profile_avatars profile_avatar_everywhere avatar_report_evidence runner_character_items runner_characters running_report running_streak_and_comeback level_reward_cosmetics monthly_challenges run_cheers saved_courses character_customization mens_hairstyles friends_see_runners_near_start runner_home_training_gpx app_release_notice; do
  args+=(-f "supabase/tests/$test.sql")
done

"$pg_bin/psql" -X -q -v ON_ERROR_STOP=1 -d runspot_test "${args[@]}" >/dev/null
echo "SQL 테스트를 모두 통과했습니다."
