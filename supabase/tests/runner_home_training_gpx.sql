\set ON_ERROR_STOP on
begin;

create function pg_temp.expect(ok boolean, message text)
returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception '%', message; end if;
end;
$$;

insert into auth.users(id,email,email_confirmed_at) values
 ('00000000-0000-0000-0000-000000000db1','discover1@example.com',now()),
 ('00000000-0000-0000-0000-000000000db2','discover2@example.com',now());
update public.profiles set nickname = '발견검증' || right(id::text, 3)
  where id in ('00000000-0000-0000-0000-000000000db1','00000000-0000-0000-0000-000000000db2');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000db1',true);
select created->>'created_at' as plan_created, created->>'start_day' as plan_day
  from (select public.training_plan('start','habit',(now() at time zone 'Asia/Seoul')::date) as created) s \gset
select public.reserve_guided_training('00000000-0000-0000-0000-000000000db4', :'plan_created'::timestamptz, 0);

select public.import_gpx_course('개인 코스',1000,'[[[37,127],[37.01,127]]]',repeat('a',64)) as imported \gset
select pg_temp.expect(public.import_gpx_course('새 이름',1000,'[[[37,127],[37.01,127]]]',repeat('a',64))->>'id'
  = :'imported'::jsonb->>'id', '같은 GPX는 중복 저장하지 않음');

reset role;
insert into public.runs(id,user_id,client_run_id,started_at,ended_at,distance_m,duration_sec,integrity_status)
values
 ('00000000-0000-0000-0000-000000000db5','00000000-0000-0000-0000-000000000db2','00000000-0000-0000-0000-000000000db4',now()-interval '20 minutes',now(),3000,1200,'verified'),
 ('00000000-0000-0000-0000-000000000db6','00000000-0000-0000-0000-000000000db1','00000000-0000-0000-0000-000000000db4',now()-interval '20 minutes',now(),3000,1200,'verified');
insert into runspot_private.crews(id,owner_id,name,description,icon)
values ('00000000-0000-0000-0000-000000000db7','00000000-0000-0000-0000-000000000db1','테스트 크루','','bolt');
insert into runspot_private.measured_run_routes(run_id,segments,sample_count)
values ('00000000-0000-0000-0000-000000000db6','[[[37,127],[37.01,127]]]',2);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000db1',true);
select pg_temp.expect(public.training_plan()->'completed'->0->>'run_id'='00000000-0000-0000-0000-000000000db6', '예약한 본인 러닝만 회차에 연결');
select public.save_course('00000000-0000-0000-0000-000000000db6','공원 코스') as course \gset
select public.crew_course_publish((:'course'::jsonb->>'id')::uuid,'00000000-0000-0000-0000-000000000db7','마포구','공원 입구');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000db2',true);
select pg_temp.expect(jsonb_array_length(public.my_courses())=0, 'GPX는 다른 계정에 공개되지 않음');
select pg_temp.expect(public.crew_course_discovery('마포')->0->>'name'='공원 코스', '공개한 크루 코스가 지역으로 검색됨');
select pg_temp.expect(jsonb_array_length(public.crew_course_discovery('종로'))=0, '지역이 다른 코스 제외');
select public.crew_course_publish((:'course'::jsonb->>'id')::uuid,null,null,null);
select pg_temp.expect(jsonb_array_length(public.crew_course_discovery('마포'))=1, '다른 계정의 공개 해제 불가');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000db1',true);
select public.crew_course_publish((:'course'::jsonb->>'id')::uuid,null,null,null);
select pg_temp.expect(jsonb_array_length(public.crew_course_discovery('마포'))=0, '본인이 공개 해제 가능');

rollback;
