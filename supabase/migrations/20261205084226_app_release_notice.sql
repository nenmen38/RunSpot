-- 앱 업데이트·공지 띠. 운영자가 SQL 편집기(서비스 권한)에서 한 줄만 고칩니다.
--   update public.app_release set latest_build = 2, notice = '12/24 02:00~03:00 점검' where id = 1;
create table public.app_release (
  id smallint primary key default 1 check (id = 1),
  min_build integer not null default 1 check (min_build >= 1),
  latest_build integer not null default 1,
  notice text check (notice is null or char_length(notice) <= 300),
  updated_at timestamptz not null default now(),
  check (latest_build >= min_build)
);
insert into public.app_release (id) values (1);

alter table public.app_release enable row level security;
create policy app_release_read on public.app_release
  for select to anon, authenticated using (true);
revoke all on public.app_release from anon, authenticated;
grant select on public.app_release to anon, authenticated;
