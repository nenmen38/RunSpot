-- 크루를 지정하지 않는 이전 앱은 기존 대시보드에 표시되는 첫 크루로 초대합니다.
-- 최신 초대 함수에서 크루장 여부·친구 관계·정원을 그대로 검사합니다.
create function public.invite_to_crew(target uuid)
returns jsonb language sql security invoker set search_path = '' as $$
  select public.invite_to_crew(target, (public.my_crew()->'crew'->>'id')::uuid);
$$;

revoke all on function public.invite_to_crew(uuid) from public, anon, authenticated;
grant execute on function public.invite_to_crew(uuid) to authenticated;

notify pgrst, 'reload schema';
