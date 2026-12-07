-- 실시간 위치 보호 범위, 조회 한도와 만료 처리
create or replace function runspot_private.publish_live_location(
  latitude double precision, longitude double precision, accuracy_m double precision, pace_sec_per_km integer, near_start boolean
) returns void language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid := auth.uid();
  previous_update timestamptz;
  previous_protection boolean;
  protected_location boolean;
  moment timestamptz;
  pace_value integer := case when pace_sec_per_km between 120 and 1800 then pace_sec_per_km end;
begin
  if owner_id is null then raise exception '로그인이 필요합니다.' using errcode='42501'; end if;
  -- 계정과 공개 설정을 잠근 뒤 인증 및 공개 범위를 검사합니다.
  perform 1 from auth.users where id=owner_id for update;
  perform 1 from public.profiles where id=owner_id for update;
  if owner_id is null or not runspot_private.can_interact() or not exists (
    select 1 from public.profiles where id=owner_id and visibility<>'private'
  ) then
    raise exception '이메일 인증과 닉네임 등록 후 프로필을 친구 또는 전체 공개로 설정해 주세요.'
      using errcode='42501';
  end if;
  if latitude is null or longitude is null or accuracy_m is null
    or not latitude between -90 and 90 or not longitude between -180 and 180
    or not accuracy_m between 0 and 100 then
    raise exception '정확한 현재 위치가 필요합니다.' using errcode='22023';
  end if;
  -- 좌표·시각·공개 범위는 같은 측정값으로 갱신합니다.
  select l.updated_at,l.near_start into previous_update,previous_protection
  from runspot_private.live_locations l where l.user_id=owner_id;
  protected_location := coalesce(publish_live_location.near_start,previous_protection,false);
  moment := clock_timestamp();
  -- 보호 반경에 새로 들어오는 경우에만 갱신 간격을 기다리지 않습니다.
  if previous_update > moment - interval '3 seconds'
     and not (protected_location and not previous_protection) then
    return;
  end if;
  insert into runspot_private.live_locations(user_id,latitude,longitude,updated_at,pace_sec,near_start)
    values(owner_id,latitude,longitude,moment,pace_value,protected_location)
    on conflict(user_id) do update set latitude=excluded.latitude,
      longitude=excluded.longitude,updated_at=excluded.updated_at,
      pace_sec=excluded.pace_sec,near_start=excluded.near_start;
end;
$$;

-- 이전 앱의 갱신에서도 이미 저장된 보호 범위를 유지합니다.
create or replace function runspot_private.update_my_live_location(
  latitude double precision,longitude double precision,accuracy_m double precision,pace_sec_per_km integer
) returns void language sql security definer set search_path='' as $$
  select runspot_private.publish_live_location(latitude,longitude,accuracy_m,pace_sec_per_km,null);
$$;

-- 전체 공개 위치는 조회 거리와 정렬을 계산하기 전에 정밀도를 낮춥니다.
create function runspot_private.visible_live_locations()
returns table(user_id uuid,nickname text,latitude double precision,longitude double precision,
  updated_at timestamptz,is_friend boolean,pace_sec integer)
language sql stable set search_path='' as $$
  select l.user_id,p.nickname,
    case when relation.is_friend then l.latitude else round(l.latitude::numeric,3)::double precision end,
    case when relation.is_friend then l.longitude else round(l.longitude::numeric,3)::double precision end,
    case when relation.is_friend then l.updated_at
      else date_bin(interval '30 seconds',l.updated_at,'2000-01-01 UTC'::timestamptz) end,
    relation.is_friend,l.pace_sec
  from runspot_private.live_locations l
  join public.profiles p on p.id=l.user_id
  cross join lateral (select exists(
    select 1 from public.friendships f where f.user_low=least(auth.uid(),l.user_id)
      and f.user_high=greatest(auth.uid(),l.user_id) and f.status='accepted'
  ) as is_friend) relation
  where l.updated_at>now()-interval '2 minutes' and p.nickname is not null
    and runspot_private.can_view_location(l.user_id)
    and (not l.near_start or relation.is_friend);
$$;

create table runspot_private.location_lookup_limits (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_started_at timestamptz not null,
  requests integer not null
);
alter table runspot_private.location_lookup_limits enable row level security;
revoke all on runspot_private.location_lookup_limits from public,anon,authenticated;
create index location_lookup_limits_expiry on runspot_private.location_lookup_limits(window_started_at);
create index live_locations_expiry on runspot_private.live_locations(updated_at);

create function runspot_private.consume_location_lookup()
returns void language plpgsql set search_path='' as $$
declare moment timestamptz := clock_timestamp();
begin
  insert into runspot_private.location_lookup_limits as quota(user_id,window_started_at,requests)
    values(auth.uid(),moment,1)
  on conflict(user_id) do update set
    requests=case when quota.window_started_at<=moment-interval '1 minute' then 1 else quota.requests+1 end,
    window_started_at=case when quota.window_started_at<=moment-interval '1 minute'
      then moment else quota.window_started_at end
  where quota.window_started_at<=moment-interval '1 minute' or quota.requests<60;
  if not found then
    raise sqlstate 'PT429' using message='위치 조회가 너무 많습니다. 잠시 후 다시 시도해 주세요.';
  end if;
end;
$$;

create function runspot_private.purge_expired_live_locations()
returns void language plpgsql set search_path='' as $$
begin
  delete from runspot_private.live_locations where updated_at<=now()-interval '2 minutes';
  delete from runspot_private.location_lookup_limits where window_started_at<=now()-interval '2 minutes';
end;
$$;

revoke all on function runspot_private.visible_live_locations(),
  runspot_private.consume_location_lookup(),runspot_private.purge_expired_live_locations()
  from public,anon,authenticated,service_role;
select cron.schedule('runspot-live-location-expiry','* * * * *',
  'select runspot_private.purge_expired_live_locations();');

create or replace function runspot_private.map_nearby_runners_at(viewer_latitude double precision,viewer_longitude double precision,radius_m integer)
returns table(user_id uuid,nickname text,latitude double precision,longitude double precision,
  distance_m double precision,updated_at timestamptz,is_friend boolean,frame text,frame_color text,pace_sec integer)
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null or not runspot_private.is_active(auth.uid()) then
    raise exception '로그인과 계정 상태를 확인해 주세요.' using errcode='42501';
  end if;
  if viewer_latitude is null or viewer_latitude not between -90 and 90
    or viewer_longitude is null or viewer_longitude not between -180 and 180
    or radius_m is null or radius_m not between 1 and 5000 then
    raise exception '조회 위치와 반경을 확인해 주세요.' using errcode='22023';
  end if;
  if not runspot_private.can_interact() then return; end if;
  perform runspot_private.consume_location_lookup();
  return query
    select candidate.user_id,candidate.nickname,candidate.latitude,candidate.longitude,
      candidate.distance_m,candidate.updated_at,candidate.is_friend,s.frame,
      case when s.frame is not null then s.color end,
      case when candidate.is_friend then candidate.pace_sec end
    from (
      select p.*,6371000*acos(least(1.0,greatest(-1.0,
        sin(radians(viewer_latitude))*sin(radians(p.latitude))+
        cos(radians(viewer_latitude))*cos(radians(p.latitude))*
        cos(radians(p.longitude-viewer_longitude))))) as distance_m
      from runspot_private.visible_live_locations() p
    ) candidate
    left join runspot_private.frame_settings s on s.user_id=candidate.user_id
    where candidate.distance_m<=radius_m
    order by candidate.distance_m,candidate.user_id limit 200;
end;
$$;

create or replace function runspot_private.nearby_locations(radius_m integer)
returns table(user_id uuid,latitude double precision,longitude double precision)
language plpgsql security definer set search_path='' as $$
begin
  if radius_m is null or radius_m not between 1 and 5000 then
    raise exception '조회 반경은 1~5000미터입니다.' using errcode='22023';
  end if;
  if not runspot_private.can_interact() then return; end if;
  perform runspot_private.consume_location_lookup();
  return query
    select other.user_id,other.latitude,other.longitude
    from runspot_private.live_locations mine
    cross join runspot_private.visible_live_locations() other
    where mine.user_id=auth.uid() and mine.updated_at>now()-interval '2 minutes'
      and 6371000*acos(least(1.0,greatest(-1.0,
        sin(radians(mine.latitude))*sin(radians(other.latitude))+
        cos(radians(mine.latitude))*cos(radians(other.latitude))*
        cos(radians(other.longitude-mine.longitude)))))<=radius_m
    order by other.user_id limit 200;
end;
$$;

create or replace function runspot_private.map_nearby_runners(radius_m integer)
returns table(user_id uuid,nickname text,latitude double precision,longitude double precision,
  distance_m double precision,updated_at timestamptz)
language sql security definer set search_path = '' as $$
  select nearby.user_id,profile.nickname,nearby.latitude,nearby.longitude,
    6371000*acos(least(1.0,greatest(-1.0,
      sin(radians(mine.latitude))*sin(radians(nearby.latitude))+
      cos(radians(mine.latitude))*cos(radians(nearby.latitude))*
      cos(radians(nearby.longitude-mine.longitude))))),case when exists(select 1 from public.friendships f
      where f.user_low=least(auth.uid(),other.user_id) and f.user_high=greatest(auth.uid(),other.user_id)
        and f.status='accepted') then other.updated_at
      else date_bin(interval '30 seconds',other.updated_at,'2000-01-01 UTC'::timestamptz) end
  from runspot_private.nearby_locations(radius_m) nearby
  join public.profiles profile on profile.id=nearby.user_id and profile.nickname is not null
  join runspot_private.live_locations other on other.user_id=nearby.user_id
  join runspot_private.live_locations mine on mine.user_id=auth.uid()
  order by 5,nearby.user_id;
$$;
create or replace function public.map_nearby_runners_at(viewer_latitude double precision,viewer_longitude double precision,radius_m integer default 1000)
returns table(user_id uuid,nickname text,latitude double precision,longitude double precision,
  distance_m double precision,updated_at timestamptz,is_friend boolean,frame text,frame_color text,pace_sec integer)
language sql security invoker set search_path='' as $$
  select * from runspot_private.map_nearby_runners_at(viewer_latitude,viewer_longitude,radius_m);
$$;

create or replace function public.map_nearby_runners(radius_m integer default 1000)
returns table(user_id uuid,nickname text,latitude double precision,longitude double precision,
  distance_m double precision,updated_at timestamptz)
language sql security invoker set search_path = '' as $$
  select * from runspot_private.map_nearby_runners(radius_m);
$$;

create or replace function public.nearby_locations(radius_m integer default 1000)
returns table(user_id uuid,latitude double precision,longitude double precision)
language sql security invoker set search_path = '' as $$
  select * from runspot_private.nearby_locations(radius_m);
$$;

-- 신고 창구에 관계없이 중복 확인 뒤 같은 잠금과 24시간 한도를 적용합니다.
create function runspot_private.check_report_quota(viewer uuid)
returns void language plpgsql set search_path='' as $$
begin
  if (select count(*) from runspot_private.moderation_cases c
      where c.reporter_id=viewer and c.created_at>now()-interval '1 day')>=20 then
    raise exception '신고는 하루에 20개까지 접수할 수 있습니다.' using errcode='22023';
  end if;
end;
$$;
revoke all on function runspot_private.check_report_quota(uuid) from public,anon,authenticated,service_role;

-- 계정 신고의 분류는 남기고 상세 사유는 증거와 같은 기간만 보관합니다.
alter table runspot_private.moderation_cases add column report_category text;
update runspot_private.moderation_cases
set report_category=split_part(reason,E'\n',1),
  reason=btrim(substring(reason from length(split_part(reason,E'\n',1))+1),E' \t\r\n')
where kind='account';

create or replace function runspot_private.report_board_comment(comment_id uuid,requested_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare viewer uuid:=runspot_private.require_board_viewer(); item runspot_private.board_comments;
 post runspot_private.board_posts; reason_value text:=btrim(requested_reason);
begin
 if not runspot_private.can_interact() then raise exception '이메일 인증과 닉네임 등록 후 신고할 수 있습니다.' using errcode='42501'; end if;
 if reason_value is null or length(reason_value) not between 1 and 500 then
  raise exception '신고 사유를 1~500자로 입력해 주세요.' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('reporter:'||viewer::text,0));
 select * into item from runspot_private.board_comments c where c.id=comment_id;
 if not found then raise exception '조회할 수 없는 댓글입니다.' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('board_reports:post:'||item.post_id::text,0));
 select * into post from runspot_private.board_posts p where p.id=item.post_id for share;
 perform runspot_private.require_visible_board_post(item.post_id,viewer);
 select * into item from runspot_private.board_comments c where c.id=comment_id for share;
 if not found or not runspot_private.board_author_visible(item.author_id,viewer)
  or (item.parent_id is not null and not exists(select 1 from runspot_private.board_comments parent
    where parent.id=item.parent_id and runspot_private.board_author_visible(parent.author_id,viewer))) then
  raise exception '조회할 수 없는 댓글입니다.' using errcode='42501'; end if;
 if item.author_id=viewer then raise exception '본인 댓글은 신고할 수 없습니다.' using errcode='22023'; end if;
 if exists(select 1 from runspot_private.board_reports r where r.comment_id=report_board_comment.comment_id and r.reporter_id=viewer) then return; end if;
 perform runspot_private.check_report_quota(viewer);
 insert into runspot_private.board_reports(post_id,comment_id,reporter_id,author_id,snapshot,reason)
 values(item.post_id,item.id,viewer,item.author_id,jsonb_build_object('title',post.title,'body',item.body,
  'nickname',coalesce((select nickname from public.profiles where id=item.author_id),'닉네임 없음'),
  'parent_id',item.parent_id,'created_at',item.created_at),reason_value);
end;
$$;

create or replace function runspot_private.report_board_post(post_id uuid,requested_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare viewer uuid:=runspot_private.require_board_viewer(); item runspot_private.board_posts; reason_value text:=btrim(requested_reason);
begin
 if not runspot_private.can_interact() then raise exception '이메일 인증과 닉네임 등록 후 신고할 수 있습니다.' using errcode='42501'; end if;
 if reason_value is null or length(reason_value) not between 1 and 500 then
  raise exception '신고 사유를 1~500자로 입력해 주세요.' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('reporter:'||viewer::text,0));
 perform pg_advisory_xact_lock(hashtextextended('board_reports:post:'||post_id::text,0));
 select * into item from runspot_private.board_posts p where p.id=post_id for share;
 if not found or not runspot_private.board_author_visible(item.author_id,viewer)
   or (item.board='local' and item.region is distinct from runspot_private.my_board_region()) then
  raise exception '조회할 수 없는 게시글입니다.' using errcode='42501'; end if;
 if item.author_id=viewer then raise exception '본인 글은 신고할 수 없습니다.' using errcode='22023'; end if;
 if exists(select 1 from runspot_private.board_reports r where r.post_id=report_board_post.post_id and r.comment_id is null and r.reporter_id=viewer) then return; end if;
 perform runspot_private.check_report_quota(viewer);
 insert into runspot_private.board_reports(post_id,reporter_id,author_id,snapshot,reason)
 values(item.id,viewer,item.author_id,runspot_private.board_post_json(item,viewer),reason_value);
end;
$$;

create or replace function runspot_private.report_chat(message_id bigint,reason text)
returns void language plpgsql security definer set search_path='' as $$
declare m runspot_private.friend_messages; viewer uuid:=auth.uid(); context_rows jsonb;
begin
 if not runspot_private.can_interact() then raise exception '로그인과 인증이 필요합니다.' using errcode='42501'; end if;
 if reason is null or length(btrim(reason)) not between 1 and 500 then raise exception '신고 사유를 1~500자로 입력해 주세요.' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('reporter:'||viewer::text,0));
 select * into m from runspot_private.friend_messages where id=message_id for share;
 if not found or m.recipient_id<>viewer then raise exception '받은 메시지만 신고할 수 있습니다.' using errcode='42501'; end if;
 if exists(select 1 from runspot_private.moderation_cases c where c.message_id=m.id and c.reporter_id=viewer) then return; end if;
 if m.kind='deleted' then raise exception '이미 삭제된 메시지입니다.' using errcode='22023'; end if;
 perform runspot_private.check_report_quota(viewer);
 -- 신고 대상과 직전 세 메시지의 텍스트 요약만 증거로 보존합니다.
 select coalesce(jsonb_agg(to_jsonb(x) order by x.id),'[]') into context_rows from (
   select id,sender_id,body,kind,sent_at from runspot_private.friend_messages
   where user_low=m.user_low and user_high=m.user_high and id<m.id order by id desc limit 3
 ) x;
 insert into runspot_private.moderation_cases(message_id,reporter_id,author_id,kind,evidence,photo,reason)
 values(m.id,viewer,m.sender_id,'chat',jsonb_build_object('body',m.body,'kind',m.kind,
   'run_summary',m.run_summary-'source_id','context',context_rows),m.photo,btrim(reason));
end;
$$;

create or replace function runspot_private.report_meetup(meetup_id uuid,reason text)
returns void language plpgsql security definer set search_path='' as $$
declare m runspot_private.meetups; viewer uuid:=auth.uid();
begin
 if not runspot_private.can_interact() then raise exception '로그인과 인증이 필요합니다.' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('reporter:'||viewer::text,0));
 select * into m from runspot_private.meetups where id=meetup_id;
 if not found or m.host_id=viewer or not runspot_private.meetup_visible(m.host_id) then raise exception '신고할 모임을 확인해 주세요.' using errcode='42501'; end if;
 if reason is null or length(btrim(reason)) not between 1 and 500 then raise exception '신고 사유를 입력해 주세요.' using errcode='22023'; end if;
 if exists(select 1 from runspot_private.moderation_cases c where c.meetup_id=m.id and c.reporter_id=viewer) then return; end if;
 perform runspot_private.check_report_quota(viewer);
 insert into runspot_private.moderation_cases(meetup_id,reporter_id,author_id,kind,evidence,reason)
 values(m.id,viewer,m.host_id,'meetup',jsonb_build_object('title',m.title,'body',m.region||' · '||m.place||' · '||m.starts_at::text),btrim(reason));
end;
$$;

create or replace function runspot_private.report_avatar(target uuid,version_id uuid,jpeg text,reason text)
returns void language plpgsql security definer set search_path='' as $$
declare viewer uuid := auth.uid(); bytes bytea; category text := split_part(reason,E'\n',1);
begin
  if viewer is null or not runspot_private.can_interact() or target=viewer
      or not runspot_private.board_author_visible(target,viewer) then
    raise exception '신고할 수 없는 프로필입니다.' using errcode='42501';
  end if;
  if reason is null or length(reason)>500 or category not in ('욕설·비방','스팸·광고','음란·불법 콘텐츠','개인정보 노출','기타')
     or (category='기타' and substring(reason from length(category)+1) !~ '[^[:space:]]') then
    raise exception '신고 분류와 사유를 확인해 주세요.' using errcode='22023';
  end if;
  bytes := runspot_private.avatar_jpeg(jpeg,307200);
  if not exists(select 1 from runspot_private.avatar_versions v where v.version=version_id
                and v.owner_id=target and v.photo_hash=sha256(bytes)) then
    raise exception '확인할 수 없는 프로필 사진입니다.' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('reporter:'||viewer::text,0));
  if exists(select 1 from runspot_private.moderation_cases where avatar_version=version_id and reporter_id=viewer) then return; end if;
  perform runspot_private.check_report_quota(viewer);
  insert into runspot_private.moderation_cases(reporter_id,author_id,kind,avatar_version,evidence,photo,reason)
    values(viewer,target,'avatar',version_id,'{}',bytes,btrim(reason));
end;
$$;

create or replace function runspot_private.report_account(target uuid,reason text)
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
  perform runspot_private.check_report_quota(viewer);

  -- 계정 신고에는 사진이나 대화 내용을 복사하지 않습니다.
  insert into runspot_private.moderation_cases(reporter_id,author_id,kind,evidence,reason,report_category)
    values(viewer,target,'account','{}'::jsonb,
      btrim(substring(reason from length(category)+1),E' \t\r\n'),category);
end;
$$;

create or replace function runspot_private.moderation_list(mode text,target_id uuid default null,before_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception '로그인이 필요합니다.' using errcode='42501'; end if;
 if mode<>'mine' and runspot_private.staff_role() is null then raise exception '관리자 권한과 다중 인증이 필요합니다.' using errcode='42501'; end if;
 if mode='cases' then
   return (select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc),'[]') from (
     select c.id,c.kind,c.author_id,p.nickname,c.evidence,
       case when c.kind='account' then concat_ws(E'\n',c.report_category,nullif(c.reason,''))
         else c.reason end as reason,c.created_at,c.photo is not null as has_photo,
       c.author_id=auth.uid() as conflict
     from runspot_private.moderation_cases c left join public.profiles p on p.id=c.author_id
     where c.status='open' and (before_id is null or c.id<before_id) order by c.id desc limit 50
   )x);
 elsif mode in ('mine','history','appeals') then
   return (select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc),'[]') from (
     select a.id,a.user_id,p.nickname,a.kind,a.reason,a.created_at,a.expires_at,a.revoked_at,
       a.appeal,a.appeal_status,a.appeal_note,
       a.revoked_at is null and a.kind<>'warning' and (a.expires_at is null or a.expires_at>now()) as active,
       a.user_id=auth.uid() as conflict
     from runspot_private.moderation_actions a left join public.profiles p on p.id=a.user_id
     where (case mode when 'mine' then a.user_id=auth.uid() when 'history' then (target_id is null or a.user_id=target_id)
       else a.appeal_status='pending' end)
     and (before_id is null or a.id<before_id) order by a.id desc limit 50
   )x);
 end if;
 raise exception '조회 종류를 확인해 주세요.' using errcode='22023';
end;
$$;

create or replace function runspot_private.purge_expired_report_evidence()
returns integer language sql set search_path = '' as $$
  with expired as materialized (
    select c.id
    from runspot_private.moderation_cases c
    left join runspot_private.moderation_actions a on a.case_id = c.id
    where c.status <> 'open'
      and c.resolved_at < now() - interval '90 days'
      and c.evidence_purged_at is null
      and a.appeal_status is distinct from 'pending'
      and (a.appeal_resolved_at is null or a.appeal_resolved_at < now() - interval '90 days')
    order by c.resolved_at, c.id
    limit 500
    for update of c skip locked
  ), purged as (
    update runspot_private.moderation_cases c
    set evidence = '{}'::jsonb, photo = null, evidence_purged_at = now(),
      reason = case when c.kind='account' then '' else '상세 사유 파기' end
    from expired
    where c.id = expired.id
    returning c.board_report_id
  ), board_snapshots as (
    -- 사진 경로가 남아 있지 않으면 운영 작업자가 미사용 원본을 Storage API로 정리합니다.
    update runspot_private.board_reports r
    set snapshot = '{}'::jsonb, reason = '상세 사유 파기'
    from purged p
    where r.id = p.board_report_id
  )
  select count(*)::integer from purged;
$$;
update runspot_private.board_reports r
set reason='상세 사유 파기'
from runspot_private.moderation_cases c
where c.board_report_id=r.id and c.evidence_purged_at is not null;
update runspot_private.moderation_cases
set reason=case when kind='account' then '' else '상세 사유 파기' end
where evidence_purged_at is not null;

notify pgrst,'reload schema';
