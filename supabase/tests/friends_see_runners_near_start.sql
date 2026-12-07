\set ON_ERROR_STOP on
begin;
create function pg_temp.ok(ok boolean,message text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception '%',message; end if; end; $$;
-- A(31)와 B(32)는 친구, C(33)는 모르는 사람. 모두 전체 공개.
insert into auth.users(id) values
 ('00000000-0000-0000-0000-000000000031'),
 ('00000000-0000-0000-0000-000000000032'),
 ('00000000-0000-0000-0000-000000000033');
update auth.users set email=id::text || '@example.com',email_confirmed_at=now()
  where id in ('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000032','00000000-0000-0000-0000-000000000033');
update public.profiles set nickname='러너' || right(id::text,2),visibility='public'
  where id in ('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000032','00000000-0000-0000-0000-000000000033');
insert into public.friendships(user_low,user_high,requested_by,status) values
 ('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000032','00000000-0000-0000-0000-000000000031','accepted');

-- A가 시작 지점 근처에서 위치를 올립니다.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',true);
select public.publish_live_location(37.5,127.0,10,330,true);
reset role;
select pg_temp.ok((select near_start and pace_sec=330 from runspot_private.live_locations where user_id='00000000-0000-0000-0000-000000000031'),'시작 지점 근처 표시와 페이스 저장');

-- 갱신이 제한되면 보호 범위와 좌표가 함께 유지됩니다.
set local role authenticated;
select public.publish_live_location(37.504,127.0,10,320,false);
reset role;
select pg_temp.ok((select near_start and latitude=37.5 and pace_sec=330
  from runspot_private.live_locations where user_id='00000000-0000-0000-0000-000000000031'),'거리 경계에서 보호 좌표에 공개 상태가 적용되지 않음');

-- 친구 B는 함께 출발해도 A가 보입니다.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',true);
select public.publish_live_location(37.5001,127.0,10,null,true);
select pg_temp.ok((select count(*)=1 from public.map_nearby_runners_at(37.5001,127.0,1000)
  where user_id='00000000-0000-0000-0000-000000000031' and is_friend),'친구는 시작 지점 근처에서도 보임');
select pg_temp.ok((select count(*)=1 from public.map_nearby_runners() where user_id='00000000-0000-0000-0000-000000000031'),'예전 지도 조회도 친구에게는 보임');

-- 모르는 사람 C에게는 A·B 모두 보이지 않습니다.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000033',true);
select public.publish_live_location(37.5002,127.0,10,null,false);
select pg_temp.ok((select count(*)=0 from public.map_nearby_runners_at(37.5002,127.0,1000)),'모르는 사람에게는 시작 지점 근처 위치 숨김');
select pg_temp.ok((select count(*)=0 from public.map_nearby_runners()),'예전 지도 조회도 숨김');
-- C 자신의 위치(근처 표시 없음)는 A에게 보입니다.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',true);
select pg_temp.ok((select count(*)=1 from public.map_nearby_runners_at(37.5,127.0,1000)
  where user_id='00000000-0000-0000-0000-000000000033' and not is_friend and latitude=37.5 and distance_m<1),'공개 좌표의 정밀도를 낮춘 뒤 거리 계산');
reset role;

-- A가 반경을 벗어나 다시 올리면 모르는 사람에게도 보입니다(갱신 간격 제한을 피하려고 시각을 당김).
update runspot_private.live_locations set updated_at=now()-interval '10 seconds'
  where user_id='00000000-0000-0000-0000-000000000031';
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',true);
select public.publish_live_location(37.504,127.0,10,320,false);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000033',true);
select pg_temp.ok((select count(*)=1 from public.map_nearby_runners_at(37.5002,127.0,1000)
  where user_id='00000000-0000-0000-0000-000000000031' and pace_sec is null),'반경을 벗어나면 모르는 사람에게도 보임(페이스는 친구만)');
-- 기존 함수(예전 앱)는 그대로 동작하고 근처 표시를 바꾸지 않습니다.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',true);
select pg_temp.ok((select count(*)=1 from public.map_nearby_runners_at(37.5001,127.0,1000) where user_id='00000000-0000-0000-0000-000000000031'),'친구에게 계속 보임');
reset role;
-- 이전 조회와 새 조회가 같은 서버 한도를 공유합니다.
update runspot_private.location_lookup_limits set requests=59
where user_id='00000000-0000-0000-0000-000000000032';
set local role authenticated;
select public.map_nearby_runners();
do $$
begin
  perform public.map_nearby_runners_at(37.5001,127.0,1000);
  raise exception '위치 조회 한도를 초과했습니다.';
exception when sqlstate 'PT429' then null;
end;
$$;
reset role;
update runspot_private.live_locations set updated_at=now()-interval '3 minutes'
where user_id='00000000-0000-0000-0000-000000000031';
select runspot_private.purge_expired_live_locations();
select pg_temp.ok(not exists(select 1 from runspot_private.live_locations
  where user_id='00000000-0000-0000-0000-000000000031'),'만료된 좌표가 저장소에서 삭제됨');
rollback;
