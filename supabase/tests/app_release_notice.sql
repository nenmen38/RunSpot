\set ON_ERROR_STOP on
begin;
create function pg_temp.ok(ok boolean,message text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception '%',message; end if; end; $$;

select pg_temp.ok((select count(*)=1 and min(min_build)=1 and min(latest_build)=1 from public.app_release),'기본 한 줄');

set local role anon;
select pg_temp.ok((select count(*)=1 from public.app_release),'로그인 전에도 읽기');
do $$ begin
  update public.app_release set min_build=99 where id=1;
  raise exception '앱 사용자가 출시 정보를 바꿀 수 있음';
exception when insufficient_privilege then null; end $$;
reset role;

set local role authenticated;
do $$ begin
  insert into public.app_release(id) values (1);
  raise exception '로그인 사용자가 출시 정보를 더할 수 있음';
exception when insufficient_privilege then null; end $$;
reset role;

do $$ begin
  insert into public.app_release(id) values (2);
  raise exception '두 번째 줄이 생김';
exception when check_violation then null; end $$;
do $$ begin
  update public.app_release set min_build=3, latest_build=2 where id=1;
  raise exception '최신이 최소보다 낮아짐';
exception when check_violation then null; end $$;
rollback;
