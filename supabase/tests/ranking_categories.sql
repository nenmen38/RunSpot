\set ON_ERROR_STOP on
begin;
create function pg_temp.assert_true(ok boolean,message text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception '%',message; end if; end; $$;
create function pg_temp.fails(statement text) returns boolean language plpgsql as $$
begin execute statement; return false; exception when others then return true; end; $$;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,'ranking'||n||'@example.com',now()
from generate_series(941,948) n;
update public.profiles set nickname='랭킹'||right(id::text,3),visibility='public' where right(id::text,3)::int between 941 and 948;
update public.profiles set visibility='friends' where right(id::text,3)::int=942;
update public.profiles set visibility='private' where right(id::text,3)::int=944;
update auth.users set email_confirmed_at=null where right(id::text,3)::int=948;
insert into public.friendships(user_low,user_high,requested_by,status) values
 ('00000000-0000-0000-0000-000000000941','00000000-0000-0000-0000-000000000942','00000000-0000-0000-0000-000000000941','accepted');
insert into runspot_private.blocks(blocker_id,blocked_id) values
 ('00000000-0000-0000-0000-000000000947','00000000-0000-0000-0000-000000000941');
insert into public.runs(user_id,client_run_id,started_at,ended_at,distance_m,duration_sec)
select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,gen_random_uuid(),now()-interval '30 minutes',now(),
 case n when 941 then 600 when 942 then 1200 else 2400 end,1200 from generate_series(941,948) n;
-- 같은 날 여러 번 달려도 꾸준함 점수는 하루 한 번만 인정합니다.
insert into public.runs(user_id,client_run_id,started_at,ended_at,distance_m,duration_sec)
values ('00000000-0000-0000-0000-000000000941',gen_random_uuid(),now()-interval '10 minutes',now(),600,180);
insert into public.runs(user_id,client_run_id,started_at,ended_at,distance_m,duration_sec,split_data)
select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,gen_random_uuid(),now()-interval '15 days',now()-interval '14 days',5000,
 case n when 941 then 1800 when 942 then 1500 else 1200 end,
 (select jsonb_agg(jsonb_build_object('distance_m',1000,'duration_us',case n when 941 then 360000000 when 942 then 300000000 else 240000000 end + i*0)) from generate_series(1,5) i)
from generate_series(941,943) n;
-- 기록 없는 친구도 목록에서 사라지지 않습니다.
insert into public.friendships(user_low,user_high,requested_by,status) values
 ('00000000-0000-0000-0000-000000000941','00000000-0000-0000-0000-000000000946','00000000-0000-0000-0000-000000000941','accepted');
delete from public.runs where user_id='00000000-0000-0000-0000-000000000946';
set local role anon;
select pg_temp.assert_true(pg_temp.fails('select public.runner_ranking()'),'비로그인 랭킹 거부');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000941',true);
select pg_temp.assert_true(pg_temp.fails('select public.runner_ranking(''wrong'',''all'')'),'잘못된 기준 거부');
select pg_temp.assert_true(jsonb_array_length(public.runner_ranking('distance','friends')->'entries')=3,'기록 없는 친구도 포함');
select pg_temp.assert_true((select count(*)=2 from jsonb_array_elements(public.runner_ranking('distance','friends')->'entries') e where (e->>'rank')::int=1),'같은 거리는 공동 순위');
select pg_temp.assert_true((public.runner_ranking('longest','friends')->'entries'->0->>'score')::int=1200 and (public.runner_ranking('longest','friends')->'entries'->0->>'nickname')='랭킹942','최장 거리는 합산하지 않고 단일 러닝 최대 거리');
select pg_temp.assert_true((public.runner_ranking('longest','friends')->'entries'->1->>'score')::int=600,'같은 날 여러 러닝도 개별 거리로 비교');
select pg_temp.assert_true((public.runner_ranking('consistency','friends')->'entries'->0->>'score')::int=1,'하루 여러 러닝은 하루');
select pg_temp.assert_true((public.runner_ranking('five_k','friends')->'entries'->0->>'score')::bigint=1500000000,'5km는 짧은 기록 우선이며 과거 기록도 포함');
select pg_temp.assert_true((public.runner_ranking('five_k','all')->'entries'->0->>'nickname')='랭킹943','전체 5km 순위');
select pg_temp.assert_true(not exists(select 1 from jsonb_array_elements(public.runner_ranking('distance','all')->'entries') e
 where e->>'nickname' in ('랭킹944','랭킹947','랭킹948')),'비공개·역방향 차단·미인증 제외');
select pg_temp.assert_true(exists(select 1 from jsonb_array_elements(public.runner_ranking('distance','friends')->'entries') e
 where e->>'nickname'='랭킹946' and e->>'score'='0' and e->>'rank'='0'),'기록 없는 친구는 0km·순위 없음');
select pg_temp.assert_true(exists(select 1 from jsonb_array_elements(public.runner_ranking('five_k','friends')->'entries') e
 where e->>'nickname'='랭킹946' and e->>'score'='0' and e->>'rank'='0'),'5km 미완주 친구도 기록 없이 표시');
-- 전체에서 기존 후보보다 기록이 높은 친구 공개 러너를 재현합니다.
reset role;
insert into public.runs(user_id,client_run_id,started_at,ended_at,distance_m,duration_sec)
values ('00000000-0000-0000-0000-000000000942',gen_random_uuid(),
  now()-interval '40 minutes',now(),6000,2400);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000941',true);
select pg_temp.assert_true(public.runner_ranking('distance','all')->'entries'->0
  @> '{"nickname":"랭킹942","score":7200,"rank":1}'::jsonb,
  '전체 거리 1위인 친구 공개 러너도 볼 수 있는 친구의 전체 순위에 포함');
select pg_temp.assert_true(public.runner_ranking('longest','all')->'entries'->0
  @> '{"nickname":"랭킹942","score":6000,"rank":1}'::jsonb,
  '최장 거리에도 같은 공개 범위 적용');
select pg_temp.assert_true(exists(select 1 from jsonb_array_elements(public.runner_ranking('distance','all')->'entries') e
  where e->>'nickname'='랭킹943'),'친구가 아닌 전체 공개 러너는 전체에 포함');
select pg_temp.assert_true(not exists(select 1 from jsonb_array_elements(public.runner_ranking('distance','friends')->'entries') e
  where e->>'nickname'='랭킹943'),'친구 탭에서는 친구가 아닌 전체 공개 러너 제외');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000943',true);
select pg_temp.assert_true(not exists(select 1 from jsonb_array_elements(public.runner_ranking('distance','all')->'entries') e
  where e->>'nickname'='랭킹942'),'친구가 아닌 계정에는 친구 공개 기록이 보이지 않음');
-- 지난주 양쪽 경계의 종료 시각이 서로 다른 주에만 들어가는지 확인합니다.
reset role;
select (date_trunc('week', now() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul')::text as week_start \gset
insert into public.runs(user_id,client_run_id,started_at,ended_at,distance_m,duration_sec)
select '00000000-0000-0000-0000-000000000941',gen_random_uuid(),
  fixture.ended - interval '30 minutes',fixture.ended,fixture.meters,1200
from (values
  (:'week_start'::timestamptz - interval '7 days' - interval '1 second', 9000),
  (:'week_start'::timestamptz - interval '7 days', 1000),
  (:'week_start'::timestamptz - interval '1 second', 1500),
  (:'week_start'::timestamptz, 800)
) fixture(ended,meters);

-- 더 빠른 5km 결과가 둘이면 기록 날짜는 먼저 달린 날입니다.
insert into public.runs(user_id,client_run_id,started_at,ended_at,distance_m,duration_sec,split_data)
select '00000000-0000-0000-0000-000000000941',gen_random_uuid(),
  now()-make_interval(days => days),now()-make_interval(days => days)+interval '30 minutes',
  5000,1500,
  (select jsonb_agg(jsonb_build_object('distance_m',1000,'duration_us',300000000))
    from generate_series(1,5))
from (values (21),(23)) duplicate_best(days);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000941',true);
select public.runner_ranking_for_period('distance','friends',1) as previous \gset
select pg_temp.assert_true(
  (:'previous'::jsonb->>'week_started_at')::timestamptz=:'week_start'::timestamptz-interval '7 days'
  and exists(select 1 from jsonb_array_elements(:'previous'::jsonb->'entries') e
    where e @> '{"is_me":true,"score":2500}'::jsonb),
  '지난주는 한국 시간 월요일 시작부터 다음 월요일 직전까지만 집계');
select pg_temp.assert_true(exists(select 1
  from jsonb_array_elements(public.runner_ranking_for_period('longest','all',1)->'entries') e
  where e @> '{"is_me":true,"score":1500}'::jsonb),'지난주 최장 거리는 동일한 기간 사용');
select pg_temp.assert_true(exists(select 1
  from jsonb_array_elements(public.runner_ranking('distance','friends')->'entries') e
  where e @> '{"is_me":true,"score":2000}'::jsonb),'기존 조회는 이번 주 집계 유지');
select pg_temp.assert_true(pg_temp.fails('select public.runner_ranking_for_period(''distance'',''all'',-1)'),'지원하지 않는 주간 값 거절');
select pg_temp.assert_true(pg_temp.fails('select public.runner_ranking_for_period(''five_k'',''all'',1)'),'5km에는 지난주 범위 거절');
select public.runner_ranking('five_k','all') as five_k \gset
select pg_temp.assert_true(exists(select 1
  from jsonb_array_elements(:'five_k'::jsonb->'entries') e
  where e @> '{"is_me":true,"score":1500000000}'::jsonb
    and (e->>'recorded_on')::date=((now()-interval '23 days') at time zone 'Asia/Seoul')::date),
  '5km 최고 기록의 날짜는 선택된 본인 러닝의 날짜');
select pg_temp.assert_true(not exists(select 1
  from jsonb_array_elements(:'five_k'::jsonb->'entries') e
  where e->>'is_me'='false' and e ? 'recorded_on'),'타인의 5km 달성 날짜는 공개하지 않음');
rollback;
