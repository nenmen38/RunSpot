-- 게시물이나 사진이 없어도 계정 신고를 기존 관리자 목록에 접수합니다.
alter table runspot_private.moderation_cases drop constraint moderation_cases_kind_check;
alter table runspot_private.moderation_cases add constraint moderation_cases_kind_check
  check(kind in ('post','comment','chat','meetup','avatar','account'));

create unique index moderation_open_account_report
  on runspot_private.moderation_cases(reporter_id,author_id)
  where kind='account' and status='open';

create function runspot_private.report_account(target uuid,reason text)
returns void language plpgsql security definer set search_path='' as $$
declare viewer uuid := auth.uid(); category text := split_part(reason,E'\n',1);
begin
  if viewer is null or not runspot_private.can_interact()
     or target is null or target=viewer
     or not coalesce(runspot_private.board_author_visible(target,viewer),false)
     or not exists(select 1 from public.profiles where id=target and nickname is not null) then
    raise exception '신고할 수 없는 계정입니다.' using errcode='42501';
  end if;
  if reason is null or length(reason)>500
     or category not in ('욕설·비방','스팸·광고','음란·불법 콘텐츠','개인정보 노출','기타')
     or (category='기타' and substring(reason from length(category)+1) !~ '[^[:space:]]') then
    raise exception '신고 분류와 사유를 확인해 주세요.' using errcode='22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('reporter:'||viewer::text,0));
  -- 전송 재시도는 같은 신고를 추가하지 않습니다.
  if exists(select 1 from runspot_private.moderation_cases c
            where c.kind='account' and c.reporter_id=viewer and c.author_id=target
              and (c.status='open' or c.created_at>now()-interval '1 day')) then
    return;
  end if;
  if (select count(*) from runspot_private.moderation_cases c
      where c.reporter_id=viewer and c.created_at>now()-interval '1 day')>=20 then
    raise exception '하루 신고 한도에 도달했습니다.' using errcode='22023';
  end if;

  -- 계정 신고에는 사진이나 대화 내용을 복사하지 않습니다.
  insert into runspot_private.moderation_cases(reporter_id,author_id,kind,evidence,reason)
    values(viewer,target,'account','{}'::jsonb,btrim(reason));
end;
$$;

create function public.report_account(target uuid,reason text)
returns void language sql security invoker set search_path='' as $$
  select runspot_private.report_account(target,reason);
$$;
revoke all on function public.report_account(uuid,text),runspot_private.report_account(uuid,text)
  from public,anon,authenticated;
grant execute on function public.report_account(uuid,text),runspot_private.report_account(uuid,text)
  to authenticated;
