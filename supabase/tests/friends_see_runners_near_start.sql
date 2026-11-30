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
  where user_id='00000000-0000-0000-0000-000000000033' and not is_friend),'반경 밖 위치는 누구에게나 보임');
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
rollback;
