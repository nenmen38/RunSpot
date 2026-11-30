-- 친구와 함께 달릴 때 서로의 위치가 지도에 보이도록 합니다.
-- 러닝 시작 지점(집·직장 근처 숨김 반경) 안에서 보낸 위치에는 near_start 표시를 붙이고,
-- 이 표시가 붙은 위치는 모르는 사람에게는 숨기고 수락된 친구에게만 보여 줍니다.

alter table runspot_private.live_locations
  add column if not exists near_start boolean not null default false;

-- 위치를 올리면서 '시작 지점 근처'인지도 함께 저장합니다(검사·갱신 간격은 기존 함수와 같습니다).
create function runspot_private.publish_live_location(
  latitude double precision, longitude double precision, accuracy_m double precision,
  pace_sec_per_km integer, near_start boolean
) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform runspot_private.update_my_live_location(latitude,longitude,accuracy_m,pace_sec_per_km);
  update runspot_private.live_locations l
    set near_start=coalesce(publish_live_location.near_start,false)
    where l.user_id=auth.uid() and l.near_start is distinct from coalesce(publish_live_location.near_start,false);
end;
$$;
create function public.publish_live_location(
  latitude double precision, longitude double precision, accuracy_m double precision,
  pace_sec_per_km integer default null, near_start boolean default false
) returns void language sql security invoker set search_path = '' as $$
  select runspot_private.publish_live_location(latitude,longitude,accuracy_m,pace_sec_per_km,near_start);
$$;
revoke all on function
  runspot_private.publish_live_location(double precision,double precision,double precision,integer,boolean),
  public.publish_live_location(double precision,double precision,double precision,integer,boolean)
  from public,anon,authenticated;
grant execute on function
  runspot_private.publish_live_location(double precision,double precision,double precision,integer,boolean),
  public.publish_live_location(double precision,double precision,double precision,integer,boolean)
  to authenticated;

-- 지도 조회: 시작 지점 근처 표시가 붙은 위치는 친구에게만 돌려줍니다(나머지는 이전과 같습니다).
create or replace function runspot_private.map_nearby_runners_at(viewer_latitude double precision,viewer_longitude double precision,radius_m integer)
returns table(user_id uuid,nickname text,latitude double precision,longitude double precision,
  distance_m double precision,updated_at timestamptz,is_friend boolean,frame text,frame_color text,pace_sec integer)
language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null or not runspot_private.is_active(auth.uid()) then
    raise exception '로그인과 계정 상태를 확인해 주세요.' using errcode='42501';
  end if;
  if viewer_latitude is null or viewer_latitude not between -90 and 90
    or viewer_longitude is null or viewer_longitude not between -180 and 180
    or radius_m is null or radius_m not between 1 and 5000 then
    raise exception '조회 위치와 반경을 확인해 주세요.' using errcode='22023';
  end if;
  return query
    select candidate.user_id,candidate.nickname,candidate.latitude,candidate.longitude,candidate.distance_m,
      candidate.updated_at,candidate.is_friend,s.frame,case when s.frame is not null then s.color end,
      case when candidate.is_friend then candidate.pace_sec end
    from (
      select l.user_id,p.nickname,l.latitude,l.longitude,l.updated_at,l.pace_sec,l.near_start,
        exists(select 1 from public.friendships f where f.user_low=least(auth.uid(),l.user_id)
          and f.user_high=greatest(auth.uid(),l.user_id) and f.status='accepted') as is_friend,
        6371000*acos(least(1.0,greatest(-1.0,
          sin(radians(map_nearby_runners_at.viewer_latitude))*sin(radians(l.latitude))+
          cos(radians(map_nearby_runners_at.viewer_latitude))*cos(radians(l.latitude))*
          cos(radians(l.longitude-map_nearby_runners_at.viewer_longitude))))) as distance_m
      from runspot_private.live_locations l join public.profiles p on p.id=l.user_id
      where l.updated_at>now()-interval '2 minutes' and p.nickname is not null
        and runspot_private.can_view_location(l.user_id)
    ) candidate
    left join runspot_private.frame_settings s on s.user_id=candidate.user_id
    where candidate.distance_m<=radius_m
      -- 시작 지점(집) 근처에서 보낸 위치는 친구에게만 보입니다.
      and (not candidate.near_start or candidate.is_friend)
    order by candidate.distance_m,candidate.user_id limit 200;
end;
$$;

-- 예전 지도 조회(nearby_locations)도 같은 규칙을 따릅니다.
create or replace function runspot_private.nearby_locations(radius_m integer)
returns table(user_id uuid, latitude double precision, longitude double precision)
language plpgsql stable security definer set search_path = '' as $$
begin
  if radius_m is null or radius_m not between 1 and 5000 then
    raise exception '조회 반경은 1~5000미터입니다.' using errcode='22023';
  end if;
  return query
  select other.user_id,other.latitude,other.longitude
  from runspot_private.live_locations mine,runspot_private.live_locations other
  where mine.user_id=auth.uid()
    and mine.updated_at>now()-interval '2 minutes'
    and other.updated_at>now()-interval '2 minutes'
    and runspot_private.can_view_location(other.user_id)
    and (not other.near_start or exists(
      select 1 from public.friendships f where f.user_low=least(auth.uid(),other.user_id)
        and f.user_high=greatest(auth.uid(),other.user_id) and f.status='accepted'))
    and 6371000*acos(least(1.0,greatest(-1.0,
      sin(radians(mine.latitude))*sin(radians(other.latitude))+
      cos(radians(mine.latitude))*cos(radians(other.latitude))*
      cos(radians(other.longitude-mine.longitude)))))<=radius_m
  order by other.user_id limit 200;
end;
$$;

notify pgrst,'reload schema';
