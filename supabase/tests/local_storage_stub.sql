-- 격리된 빈 PostgreSQL에서만 사용하는 Supabase Storage 대역입니다.
-- 실제 Supabase에는 실행하지 않습니다.
create schema storage;
create table storage.buckets(
  id text primary key,
  name text not null,
  public boolean not null default false,
  file_size_limit bigint,
  allowed_mime_types text[]
);
create table storage.objects(
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets(id),
  name text not null,
  owner uuid default auth.uid(),
  created_at timestamptz not null default now(),
  unique(bucket_id,name)
);
alter table storage.objects enable row level security;
grant usage on schema storage to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to authenticated;
grant all on storage.objects, storage.buckets to service_role;

-- 저장소 라우트가 전달하는 작업을 테스트 세션에서 지정합니다.
create function storage.allow_only_operation(operation text) returns boolean
language sql stable set search_path='' as $$
  select coalesce(nullif(current_setting('runspot_test.storage_operation',true),'')=operation,false);
$$;
create function storage.allow_any_operation(operations text[]) returns boolean
language sql stable set search_path='' as $$
  select coalesce(nullif(current_setting('runspot_test.storage_operation',true),'')=any(operations),false);
$$;
