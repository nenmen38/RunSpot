create function runspot_private.runner_ranking_for_period(category text,audience text,week_offset integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  viewer uuid := auth.uid();
  start_local timestamp;
  week_start timestamptz;
  week_end timestamptz;
  result jsonb;
begin
  if viewer is null or not runspot_private.is_active(viewer) then
    raise exception '로그인이 필요합니다.' using errcode='42501';
  end if;
  if category is null or category not in ('distance','consistency','longest','five_k') or audience is null or audience not in ('friends','all') then
    raise exception '랭킹 기준을 확인해 주세요.' using errcode='22023';
  end if;
  if week_offset is null or week_offset not in (0, 1) or (category='five_k' and week_offset<>0) then
    raise exception '랭킹 집계 기간을 확인해 주세요.' using errcode='22023';
  end if;
  -- 종료 시각으로 집계하며 월요일 00시는 새 주에만 포함합니다.
  start_local := date_trunc('week',now() at time zone 'Asia/Seoul') - make_interval(days => week_offset * 7);
  week_start := start_local at time zone 'Asia/Seoul';
  week_end := (start_local + interval '7 days') at time zone 'Asia/Seoul';
  if not runspot_private.can_interact() then
    return jsonb_build_object('can_interact',false,'week_started_at',week_start,'entries','[]'::jsonb);
  end if;
  with participants as materialized (
    select p.id,p.nickname from public.profiles p
    where p.id=viewer or (
      p.nickname is not null and runspot_private.email_verified(p.id)
      and runspot_private.can_read(p.id,p.visibility)
      -- 전체는 열람 가능한 러너를 모두 포함합니다. 친구 탭에서만 수락된 친구로 한정합니다.
      and (audience='all' or exists(
        select 1 from public.friendships f
        where f.user_low=least(viewer,p.id) and f.user_high=greatest(viewer,p.id)
          and f.status='accepted'
      ))
    )
  ), eligible as materialized (
    select r.id,r.user_id,r.distance_m,r.ended_at,r.split_data,
      case when category='five_k' and r.user_id=viewer
        then (r.started_at at time zone 'Asia/Seoul')::date end as run_day
    from public.runs r join participants p on p.id=r.user_id
    where r.ended_at<=now() and r.distance_m>=300 and r.duration_sec>0
      and not r.review_pending and r.integrity_status<>'rejected'
      and (category='five_k' or (r.ended_at>=week_start and r.ended_at<week_end))
      and (category<>'five_k' or r.distance_m>=5000)
  ), splits as (
    select r.user_id,r.id,r.run_day,s.ordinality,
      (s.value->>'distance_m')::numeric as metres,(s.value->>'duration_us')::bigint as micros
    from eligible r cross join lateral jsonb_array_elements(r.split_data) with ordinality s
    where category='five_k'
  ), windows as (
    select user_id,run_day,count(*) over w as n,min(metres) over w as metres,min(micros) over w as positive,sum(micros) over w as elapsed
    from splits window w as (partition by id order by ordinality rows between current row and 4 following)
  ), scores as (
    select user_id,case when category='distance' then floor(sum(distance_m))::bigint
      when category='longest' then floor(max(distance_m))::bigint
      else count(distinct (ended_at at time zone 'Asia/Seoul')::date) end as score
      from eligible where category<>'five_k' group by user_id
    union all
    select user_id,min(elapsed)::bigint from windows where n=5 and metres=1000 and positive>0 group by user_id
  ), my_five_k as (
    -- 동률이면 본인이 처음 달성한 날짜를 사용합니다. 다른 러너의 날짜는 조회 결과에 싣지 않습니다.
    select min(w.run_day) as recorded_on
    from windows w join scores s on s.user_id=w.user_id and s.score=w.elapsed
    where category='five_k' and w.user_id=viewer and w.n=5 and w.metres=1000 and w.positive>0
  ), ranked as (
    select case when s.score>0 then rank() over(order by case when category='five_k' then -s.score else s.score end desc nulls last) else 0 end as rank,
      p.id,p.nickname,coalesce(s.score,0) as score,p.id=viewer as is_me
    from participants p left join scores s on p.id=s.user_id
    where audience='friends' or s.score>0 or p.id=viewer
  )
  select coalesce(jsonb_agg(jsonb_build_object('rank',rank,'nickname',nickname,'score',score,'is_me',is_me)
    || case when audience='friends' then jsonb_build_object('title_badge',runspot_private.ranking_title_badge(id,viewer)) else '{}'::jsonb end
    || case when is_me and category='five_k' and score>0 then
      jsonb_build_object('recorded_on',(select recorded_on from my_five_k)) else '{}'::jsonb end
    order by (rank=0),rank,nickname,id),'[]'::jsonb) into result from ranked where (rank>0 and rank<=100) or is_me or (audience='friends' and rank=0);
  return jsonb_build_object('can_interact',true,'week_started_at',week_start,'entries',result);
end;
$$;


-- 배포된 앱의 두 인자 조회는 이번 주 기준으로 유지합니다.
create or replace function runspot_private.runner_ranking(category text,audience text)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select runspot_private.runner_ranking_for_period(category,audience,0);
$$;

create function public.runner_ranking_for_period(category text,audience text,week_offset integer)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select runspot_private.runner_ranking_for_period(category,audience,week_offset);
$$;

revoke all on function runspot_private.runner_ranking_for_period(text,text,integer),
  public.runner_ranking_for_period(text,text,integer) from public,anon,authenticated;
grant execute on function runspot_private.runner_ranking_for_period(text,text,integer),
  public.runner_ranking_for_period(text,text,integer) to authenticated;
notify pgrst, 'reload schema';
