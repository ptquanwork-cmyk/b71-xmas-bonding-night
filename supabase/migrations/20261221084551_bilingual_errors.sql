create or replace function public._me(p_code text) returns smallint
language plpgsql stable security definer set search_path = '' as $$
declare v smallint;
begin
  select id into v from public.players where code = upper(btrim(p_code));
  if v is null then raise exception 'Wrong personal code · Mã cá nhân không đúng'; end if;
  return v;
end $$;

create or replace function public.join_game(p_id int, p_name text, p_avatar jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare v_code text;
begin
  if p_id < 1 or p_id > (select max_players from public.settings) then raise exception 'Invalid seat · Chỗ không hợp lệ'; end if;
  if exists (select 1 from public.players where id = p_id) then raise exception 'This seat was just taken · Chỗ này đã có người chọn'; end if;
  v_code := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 6));
  insert into public.players (id, full_name, avatar, code) values (p_id, btrim(p_name), coalesce(p_avatar, '{}'::jsonb), v_code);
  return v_code;
end $$;

create or replace function public.save_gift(p_code text, p_ready boolean, p_tag int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.players set gift_ready = p_ready, gift_tag = p_tag where id = public._me(p_code);
exception when unique_violation then raise exception 'Gift #% is already claimed · Số quà % đã có người nhận', p_tag, p_tag;
end $$;

create or replace function public.draw_gifts(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare ids smallint[]; own smallint[]; perm int[]; n int; ok boolean; tries int := 0;
begin
  perform public._me(p_code);
  if now() < (select party_at from public.settings) then raise exception 'The draw opens at the party · Chưa tới giờ bốc quà'; end if;
  perform pg_advisory_xact_lock(7102);
  if exists (select 1 from public.players where gets_tag is not null) then return; end if;
  select array_agg(id order by id), array_agg(gift_tag order by id) into ids, own from public.players;
  n := coalesce(array_length(ids, 1), 0);
  if n < 2 then raise exception 'Need at least 2 people · Cần ít nhất 2 người'; end if;
  loop
    tries := tries + 1;
    select array_agg(g order by random()) into perm from generate_series(1, n) g;
    ok := true;
    for i in 1..n loop
      if own[i] is not null and own[i] = perm[i] then ok := false; exit; end if;
    end loop;
    exit when ok or tries > 500;
  end loop;
  for i in 1..n loop update public.players set gets_tag = perm[i] where id = ids[i]; end loop;
end $$;
