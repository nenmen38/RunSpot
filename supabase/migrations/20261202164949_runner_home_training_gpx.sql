-- 사용자가 시작한 회차를 서버에 먼저 등록하여 오프라인 기록도 전송 시 한 번만 연결합니다.
create table runspot_private.guided_training_runs (
  user_id uuid references runspot_private.training_plans(user_id) on delete cascade,
  client_run_id uuid not null,
  session_index integer not null check (session_index between 0 and 11),
  primary key (user_id, client_run_id)
);
alter table runspot_private.guided_training_runs enable row level security;
revoke all on runspot_private.guided_training_runs from public, anon, authenticated;

create function runspot_private.reserve_guided_training(run_key uuid, plan_created_at timestamptz, target_index integer)
returns void language plpgsql security definer set search_path = '' as $$
declare
  viewer uuid := auth.uid();
  plan runspot_private.training_plans;
begin
  if not runspot_private.can_interact() then
    raise exception '로그인과 인증이 필요합니다.' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('training:' || viewer::text, 0));
  select * into plan from runspot_private.training_plans where user_id = viewer;
  if not found or plan.created_at is distinct from plan_created_at
    or run_key is null or target_index is null or target_index not between 0 and 11
    or (now() at time zone 'Asia/Seoul')::date <>
      plan.start_day + (target_index / 3) * 7 + (target_index % 3) * 2
    or exists (select 1 from runspot_private.training_completions
      where user_id = viewer and session_index = target_index) then
    raise exception '오늘의 훈련 계획을 다시 확인해 주세요.' using errcode = '22023';
  end if;
  insert into runspot_private.guided_training_runs values (viewer, run_key, target_index)
    on conflict do nothing;
end;
$$;

create function runspot_private.link_guided_training()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  target_index integer;
begin
  if not exists (select 1 from runspot_private.guided_training_runs
    where user_id = new.user_id and client_run_id = new.client_run_id) then
    return new;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('training:' || new.user_id::text, 0));
  delete from runspot_private.guided_training_runs
    where user_id = new.user_id and client_run_id = new.client_run_id
    returning session_index into target_index;
  if target_index is not null and new.duration_sec > 0 then
    insert into runspot_private.training_completions (user_id, session_index, run_id)
    values (new.user_id, target_index, new.id) on conflict do nothing;
  end if;
  return new;
end;
$$;

create trigger link_guided_training_after_run
  after insert on public.runs for each row execute function runspot_private.link_guided_training();
revoke all on function runspot_private.link_guided_training() from public, anon, authenticated;

create function public.reserve_guided_training(run_key uuid, plan_created_at timestamptz, target_index integer)
returns void language sql security invoker set search_path = ''
as $$ select runspot_private.reserve_guided_training(run_key, plan_created_at, target_index); $$;

-- 시각이 없는 GPX는 개인 코스로만 보관합니다.
alter table runspot_private.saved_courses add column imported_key text;
create unique index saved_courses_imported_key
  on runspot_private.saved_courses(user_id, imported_key) where imported_key is not null;

create function runspot_private.import_gpx_course(course_name text, meters integer, route jsonb, source_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  viewer uuid := runspot_private.require_board_viewer();
  saved runspot_private.saved_courses;
  segment jsonb;
  point jsonb;
  total integer := 0;
  simplified jsonb;
begin
  if course_name is null or length(btrim(course_name)) not between 1 and 30
    or meters is null or meters not between 1 and 500000
    or source_key is null or source_key !~ '^[0-9a-f]{64}$'
    or route is null or jsonb_typeof(route) <> 'array'
    or octet_length(route::text) > 1000000 then
    raise exception 'GPX 코스 형식을 확인해 주세요.' using errcode = '22023';
  end if;
  for segment in select value from jsonb_array_elements(route) loop
    if jsonb_typeof(segment) <> 'array' or jsonb_array_length(segment) < 1 then
      raise exception 'GPX 구간 형식을 확인해 주세요.' using errcode = '22023';
    end if;
    for point in select value from jsonb_array_elements(segment) loop
      total := total + 1;
      if total > 10000 or jsonb_typeof(point) <> 'array'
        or jsonb_array_length(point) <> 2
        or jsonb_typeof(point->0) <> 'number' or jsonb_typeof(point->1) <> 'number'
        or abs((point->>0)::numeric) > 90 or abs((point->>1)::numeric) > 180 then
        raise exception 'GPX 좌표를 확인해 주세요.' using errcode = '22023';
      end if;
    end loop;
  end loop;
  if total < 2 then
    raise exception 'GPX 좌표를 확인해 주세요.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('courses:' || viewer::text, 0));
  select * into saved from runspot_private.saved_courses
    where user_id = viewer and imported_key = source_key;
  if found then return runspot_private.course_json(saved); end if;
  if (select count(*) from runspot_private.saved_courses where user_id = viewer) >= 30 then
    raise exception '코스는 30개까지 저장할 수 있어요.' using errcode = 'P0001';
  end if;
  select jsonb_agg(points order by seg_index) into simplified
  from (
    select s.seg_index, jsonb_agg(p.point order by p.point_index) as points
    from jsonb_array_elements(route) with ordinality s(segment, seg_index)
    cross join lateral jsonb_array_elements(s.segment) with ordinality p(point, point_index)
    where (p.point_index - 1) % greatest(1, ceil(total / 400.0)::integer) = 0
      or p.point_index = jsonb_array_length(s.segment)
    group by s.seg_index
  ) kept;
  insert into runspot_private.saved_courses (user_id, name, distance_m, segments, imported_key)
    values (viewer, btrim(course_name), meters, simplified, source_key) returning * into saved;
  return runspot_private.course_json(saved);
end;
$$;

create function public.import_gpx_course(course_name text, meters integer, route jsonb, source_key text)
returns jsonb language sql security invoker set search_path = ''
as $$ select runspot_private.import_gpx_course(course_name, meters, route, source_key); $$;

-- 크루장은 실제 러닝에서 만든 개인 코스를 공개 모임 장소와 함께 소개할 수 있습니다.
create table runspot_private.crew_public_courses (
  course_id uuid primary key references runspot_private.saved_courses(id) on delete cascade,
  crew_id uuid not null references runspot_private.crews(id) on delete cascade,
  region text not null check (length(btrim(region)) between 1 and 40),
  place text not null check (length(btrim(place)) between 1 and 100),
  created_at timestamptz not null default now()
);
create index crew_public_courses_crew on runspot_private.crew_public_courses(crew_id);
create index crew_public_courses_latest on runspot_private.crew_public_courses(created_at desc, course_id);
alter table runspot_private.crew_public_courses enable row level security;
revoke all on runspot_private.crew_public_courses from public, anon, authenticated;

create function runspot_private.crew_course_discovery(region_filter text default '', own_only boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare viewer uuid := runspot_private.require_board_viewer();
begin
  if region_filter is null or length(region_filter) > 40 or own_only is null then
    raise exception '검색 지역을 확인해 주세요.' using errcode = '22023';
  end if;
  return (select coalesce(jsonb_agg(item order by created_at desc, course_id), '[]'::jsonb)
    from (
      select p.created_at, p.course_id,
        runspot_private.course_json(s) || jsonb_build_object(
          'region', p.region, 'place', p.place, 'crew_name', c.name,
          'own', s.user_id = viewer
        ) as item
      from runspot_private.crew_public_courses p
      join runspot_private.saved_courses s on s.id = p.course_id
      join runspot_private.crews c on c.id = p.crew_id
      left join public.runs r on r.id = s.run_id
      where (case when own_only then s.user_id = viewer
        else c.owner_id = s.user_id and r.integrity_status = 'verified'
          and not r.hidden and runspot_private.meetup_visible(s.user_id)
          and (region_filter = '' or position(lower(region_filter) in lower(p.region)) > 0)
        end)
      order by p.created_at desc, p.course_id
      limit case when own_only then 30 else 5 end
    ) visible);
end;
$$;

create function runspot_private.crew_course_publish(course_key uuid, crew_key uuid, region_name text, start_place text)
returns void language plpgsql security definer set search_path = '' as $$
declare viewer uuid := runspot_private.require_board_viewer();
begin
  if crew_key is null then
    delete from runspot_private.crew_public_courses p using runspot_private.saved_courses c
      where p.course_id = course_key and c.id = p.course_id and c.user_id = viewer;
    return;
  end if;
  if not exists (select 1 from runspot_private.crews where id = crew_key and owner_id = viewer)
    or not exists (select 1 from runspot_private.saved_courses s
      join public.runs r on r.id = s.run_id and r.integrity_status = 'verified' and not r.hidden
      where s.id = course_key and s.user_id = viewer) then
    raise exception '크루장은 검증된 본인 러닝 코스만 공개할 수 있어요.' using errcode = '42501';
  end if;
  if region_name is null or length(btrim(region_name)) not between 1 and 40
    or start_place is null or length(btrim(start_place)) not between 1 and 100 then
    raise exception '지역과 공개 출발 장소를 입력해 주세요.' using errcode = '22023';
  end if;
  insert into runspot_private.crew_public_courses (course_id, crew_id, region, place)
    values (course_key, crew_key, btrim(region_name), btrim(start_place))
    on conflict (course_id) do update set crew_id = excluded.crew_id,
      region = excluded.region, place = excluded.place;
end;
$$;

create function public.crew_course_discovery(region_filter text default '', own_only boolean default false)
returns jsonb language sql stable security invoker set search_path = ''
as $$ select runspot_private.crew_course_discovery(region_filter, own_only); $$;
create function public.crew_course_publish(course_key uuid, crew_key uuid, region_name text, start_place text)
returns void language sql security invoker set search_path = ''
as $$ select runspot_private.crew_course_publish(course_key, crew_key, region_name, start_place); $$;

revoke all on function runspot_private.reserve_guided_training(uuid, timestamptz, integer),
  public.reserve_guided_training(uuid, timestamptz, integer),
  runspot_private.import_gpx_course(text, integer, jsonb, text),
  public.import_gpx_course(text, integer, jsonb, text),
  runspot_private.crew_course_discovery(text, boolean), public.crew_course_discovery(text, boolean),
  runspot_private.crew_course_publish(uuid, uuid, text, text),
  public.crew_course_publish(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function runspot_private.reserve_guided_training(uuid, timestamptz, integer),
  public.reserve_guided_training(uuid, timestamptz, integer),
  runspot_private.import_gpx_course(text, integer, jsonb, text),
  public.import_gpx_course(text, integer, jsonb, text),
  runspot_private.crew_course_discovery(text, boolean), public.crew_course_discovery(text, boolean),
  runspot_private.crew_course_publish(uuid, uuid, text, text),
  public.crew_course_publish(uuid, uuid, text, text) to authenticated;
notify pgrst, 'reload schema';
