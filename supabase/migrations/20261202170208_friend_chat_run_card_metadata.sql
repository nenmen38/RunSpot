create or replace function runspot_private.friend_chat_send_content(
  peer_id uuid, message_body text, request_id uuid, reply_to bigint, jpeg text, run_id uuid
) returns void language plpgsql security definer set search_path='' as $$
declare
  viewer uuid := auth.uid();
  cleaned text := btrim(message_body);
  message_kind text := 'text';
  image_bytes bytea;
  summary jsonb;
  existing runspot_private.friend_messages%rowtype;
begin
  if viewer is null or peer_id is null or viewer=peer_id or request_id is null then
    raise exception '대화 상대를 확인해 주세요.' using errcode='42501';
  end if;
  if num_nonnulls(message_body,jpeg,run_id)<>1 then
    raise exception '한 종류의 메시지를 선택해 주세요.' using errcode='22023';
  end if;
  -- 친구 및 차단 상태 변경과 같은 순서로 잠급니다.
  perform 1 from auth.users where id in (viewer,peer_id) order by id for share;
  perform 1 from runspot_private.account_controls where user_id in (viewer,peer_id) order by user_id for share;
  perform 1 from public.profiles where id in (viewer,peer_id) order by id for update;
  if not runspot_private.can_chat_with(peer_id) then
    raise exception '친구에게만 메시지를 보낼 수 있습니다.' using errcode='42501';
  end if;
  if reply_to is not null and not exists(
    select 1 from runspot_private.friend_messages m where m.id=reply_to
      and m.user_low=least(viewer,peer_id) and m.user_high=greatest(viewer,peer_id)
  ) then
    raise exception '이 대화의 메시지에만 답장할 수 있습니다.' using errcode='22023';
  end if;
  if jpeg is not null then
    if octet_length(jpeg)>1398104 then
      raise exception '사진은 1MB 이하여야 합니다.' using errcode='22023';
    end if;
    image_bytes := decode(jpeg,'base64');
    if octet_length(image_bytes) not between 4 and 1048576
      or substring(image_bytes from 1 for 3)<>decode('ffd8ff','hex')
      or substring(image_bytes from octet_length(image_bytes)-1)<>decode('ffd9','hex') then
      raise exception 'JPEG 사진을 선택해 주세요.' using errcode='22023';
    end if;
    message_kind := 'photo';
    cleaned := '사진';
  elsif run_id is not null then
    message_kind := 'run';
    cleaned := '달리기 기록';
  end if;

  select * into existing from runspot_private.friend_messages m
    where m.sender_id=viewer and m.request_id=friend_chat_send_content.request_id;
  if found then
    if existing.recipient_id=peer_id and (
      existing.kind='deleted' or (
        existing.kind=message_kind and existing.body=cleaned
        and existing.reply_id is not distinct from reply_to
        and existing.photo is not distinct from image_bytes
        and existing.run_summary->>'source_id' is not distinct from run_id::text
      )
    ) then return; end if;
    raise exception '메시지 요청이 이미 사용되었습니다.' using errcode='22023';
  end if;
  if cleaned is null or char_length(cleaned) not between 1 and 1000 or cleaned !~ '[^[:space:]]' then
    raise exception '메시지는 1~1000자로 입력해 주세요.' using errcode='22023';
  end if;
  if run_id is not null then
    -- 한국 날짜와 기온만 더합니다. 위치·경로·정확한 시작 및 관측 시각은 공유하지 않습니다.
    select jsonb_strip_nulls(jsonb_build_object(
      'source_id',r.id,
      'distance_m',r.distance_m,
      'duration_sec',r.duration_sec,
      'run_date',(r.started_at at time zone 'Asia/Seoul')::date,
      'temperature_c',r.temperature_c
    ))
    into summary from public.runs r
    where r.id=run_id and r.user_id=viewer and not r.hidden;
    if not found then
      raise exception '공유할 수 없는 달리기 기록입니다.' using errcode='42501';
    end if;
  end if;
  if (select count(*) from runspot_private.friend_messages m
      where m.sender_id=viewer and m.sent_at>clock_timestamp()-interval '1 minute')>=30 then
    raise exception '잠시 후 메시지를 다시 보내 주세요.' using errcode='P0001';
  end if;
  if message_kind='photo' and (select count(*) from runspot_private.friend_messages m
      where m.sender_id=viewer and m.kind='photo' and m.sent_at>clock_timestamp()-interval '1 minute')>=5 then
    raise exception '잠시 후 사진을 다시 보내 주세요.' using errcode='P0001';
  end if;
  insert into runspot_private.friend_messages(sender_id,recipient_id,body,request_id,kind,reply_id,photo,run_summary)
  values(viewer,peer_id,cleaned,request_id,message_kind,reply_to,image_bytes,summary);
end;
$$;

notify pgrst, 'reload schema';
