\set ON_ERROR_STOP on
begin;
\set target '00000000-0000-0000-0000-000000000481'
\set reporter '00000000-0000-0000-0000-000000000482'
\set staff '00000000-0000-0000-0000-000000000483'
\set unverified '00000000-0000-0000-0000-000000000484'
create function pg_temp.assert_report(ok boolean,label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception '계정 신고 검증 실패: %',label; end if; end; $$;
create function pg_temp.denied(statement text,expected text) returns boolean language plpgsql as $$
begin execute statement; return false; exception when others then return sqlstate=expected; end; $$;

insert into auth.users(id,email,email_confirmed_at) values
(:'target','account481@example.com',now()),(:'reporter','account482@example.com',now()),
(:'staff','account483@example.com',now()),(:'unverified','account484@example.com',null);
update public.profiles set nickname='계정검증'||right(id::text,3)
 where id in (:'target',:'reporter',:'staff');
insert into runspot_private.user_roles(user_id,role) values(:'staff','admin');

select pg_temp.assert_report(not has_function_privilege('anon','public.report_account(uuid,text)','EXECUTE'),'비로그인 실행 권한 없음');
set local role authenticated;
select set_config('request.jwt.claim.sub',:'unverified',true);
select pg_temp.assert_report(pg_temp.denied(format('select public.report_account(%L,%L)',:'target','욕설·비방'),'42501'),'미인증 사용자 신고 거부');
select set_config('request.jwt.claim.sub',:'reporter',true);
select pg_temp.assert_report(pg_temp.denied(format('select public.report_account(%L,%L)',:'reporter','욕설·비방'),'42501'),'자기 계정 신고 거부');
select pg_temp.assert_report(pg_temp.denied('select public.report_account(null,''욕설·비방'')','42501'),'대상 누락 거부');
select pg_temp.assert_report(pg_temp.denied(format('select public.report_account(%L,%L)',:'target','기타'),'22023'),'기타 분류 상세 누락 거부');
select pg_temp.assert_report(pg_temp.denied(format('select public.report_account(%L,%L)','00000000-0000-0000-0000-000000000499','욕설·비방'),'42501'),'없는 계정 신고 거부');
select public.report_account(:'target',E'욕설·비방\n반복적으로 모욕함');
select public.report_account(:'target','스팸·광고');
select pg_temp.assert_report(pg_temp.denied('select public.moderation_list(''cases'')','42501'),'일반 사용자 관리자 목록 접근 거부');
reset role;

select id as case_id from runspot_private.moderation_cases where kind='account' and reporter_id=:'reporter' \gset
select pg_temp.assert_report((select count(*)=1 and bool_and(author_id=:'target' and photo is null and evidence='{}'::jsonb and report_category='욕설·비방' and reason='반복적으로 모욕함')
  from runspot_private.moderation_cases where kind='account' and reporter_id=:'reporter'),'사진 없는 계정 신고 및 중복 방지');
set local role authenticated;
select set_config('request.jwt.claim.sub',:'staff',true);
select set_config('request.jwt.claims','{"aal":"aal2"}',true);
select pg_temp.assert_report(exists(select 1 from jsonb_array_elements(public.moderation_list('cases')) x
  where x->>'kind'='account' and x->>'id'=:'case_id' and x->>'reason'=E'욕설·비방\n반복적으로 모욕함'),'관리자 목록에 계정 신고 표시');
select public.moderation_decide(:case_id,'warning','신고 내용 확인');
reset role;
select pg_temp.assert_report(exists(select 1 from runspot_private.moderation_actions
  where case_id=:case_id and user_id=:'target' and kind='warning'),'기존 관리자 경고 처리 연동');
select pg_temp.assert_report((select status='actioned' from runspot_private.moderation_cases where id=:case_id),'처리 상태 반영');
-- 다른 종류로 등록된 신고도 같은 한도에 포함됩니다.
insert into runspot_private.moderation_cases(reporter_id,author_id,kind,evidence,reason)
select :'reporter',:'staff','chat','{}','한도 검증' from generate_series(1,19);
set local role authenticated;
select set_config('request.jwt.claim.sub',:'reporter',true);
select pg_temp.assert_report(pg_temp.denied(format('select public.report_account(%L,%L)',:'staff','스팸·광고'),'22023'),'채팅과 계정 신고의 공통 한도');
reset role;
update runspot_private.moderation_cases set resolved_at=now()-interval '91 days' where id=:case_id;
select runspot_private.purge_expired_report_evidence();
select pg_temp.assert_report((select report_category='욕설·비방' and reason='' and evidence_purged_at is not null
  from runspot_private.moderation_cases where id=:case_id),'계정 신고 상세 사유 파기 및 분류 보존');
rollback;
