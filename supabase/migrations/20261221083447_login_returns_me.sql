drop function public.login(text);
create function public.login(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', id, 'gift_tag', gift_tag) from public.players where id = public._me(p_code);
$$;
revoke execute on function public.login(text) from public;
grant execute on function public.login(text) to anon, authenticated;
