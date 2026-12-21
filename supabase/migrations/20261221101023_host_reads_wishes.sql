-- Gift numbers are tagged by the host at the party, so drop any pre-entered ones.
update public.players set gift_tag = null where gift_tag is not null;

-- After party time any member (the host) can open every wish, to read them aloud.
create or replace function public.all_wishes(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public._me(p_code);
  if now() < (select party_at from public.settings) then
    raise exception 'Wishes open at the party · Lời chúc mở vào giờ tiệc';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('from', from_id, 'to', to_id, 'body', body) order by to_id, from_id) from public.wishes), '[]'::jsonb);
end $$;
revoke all on function public.all_wishes(text) from public;
grant execute on function public.all_wishes(text) to anon, authenticated;
