-- 사진 다운로드와 본인 파일 정리만 허용하고 새 서명 링크 발급은 차단합니다.
alter policy board_images_read on storage.objects using (
  bucket_id='board-images' and (
    (storage.allow_only_operation('object.get_authenticated')
      and runspot_private.can_read_board_image(name))
    or (storage.allow_any_operation(array['object.delete','object.delete_many'])
      and split_part(name,'/',1)=auth.uid()::text)
  )
);
notify pgrst,'reload schema';
