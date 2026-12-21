create table public.settings (
  id int primary key default 1 check (id = 1),
  party_at timestamptz not null default '2026-12-23 18:00:00+07',
  max_players int not null default 10
);
insert into public.settings default values;

create table public.players (
  id smallint primary key check (id between 1 and 10),
  full_name text not null check (char_length(full_name) between 2 and 60),
  avatar jsonb not null default '{}'::jsonb check (pg_column_size(avatar) < 2000),
  color text check (color in ('red','green')),
  gift_ready boolean not null default false,
  gift_tag smallint unique check (gift_tag between 1 and 10),
  gets_tag smallint,
  code text not null unique,
  created_at timestamptz not null default now()
);

create table public.wishes (
  from_id smallint not null references public.players(id) on delete cascade,
  to_id smallint not null references public.players(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  updated_at timestamptz not null default now(),
  primary key (from_id, to_id),
  check (from_id <> to_id)
);

-- tables are closed: no policies, no grants. Everything goes through the functions below.
alter table public.settings enable row level security;
alter table public.players enable row level security;
alter table public.wishes enable row level security;
revoke all on public.settings, public.players, public.wishes from anon, authenticated;

create function public._me(p_code text) returns smallint
language plpgsql stable security definer set search_path = '' as $$
declare v smallint;
begin
  select id into v from public.players where code = upper(btrim(p_code));
  if v is null then raise exception 'Mã cá nhân không đúng'; end if;
  return v;
end $$;

create function public.state() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'party_at', s.party_at, 'now', now(), 'max', s.max_players,
    'players', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.full_name, 'avatar', p.avatar, 'color', p.color,
        'gift_ready', p.gift_ready, 'gets_tag', p.gets_tag,
        'sent', (select count(*) from public.wishes w where w.from_id = p.id)
      ) order by p.id) from public.players p), '[]'::jsonb))
  from public.settings s;
$$;

create function public.join_game(p_id int, p_name text, p_avatar jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare v_code text;
begin
  if p_id < 1 or p_id > (select max_players from public.settings) then raise exception 'Chỗ này không hợp lệ'; end if;
  if exists (select 1 from public.players where id = p_id) then raise exception 'Chỗ này đã có người chọn rồi'; end if;
  v_code := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 6));
  insert into public.players (id, full_name, avatar, code) values (p_id, btrim(p_name), coalesce(p_avatar, '{}'::jsonb), v_code);
  return v_code;
end $$;

create function public.login(p_code text) returns smallint
language sql stable security definer set search_path = '' as $$ select public._me(p_code) $$;

create function public.save_profile(p_code text, p_name text, p_avatar jsonb) returns void
language sql security definer set search_path = '' as $$
  update public.players set full_name = btrim(p_name), avatar = coalesce(p_avatar, '{}'::jsonb) where id = public._me(p_code);
$$;

create function public.save_gift(p_code text, p_ready boolean, p_tag int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.players set gift_ready = p_ready, gift_tag = p_tag where id = public._me(p_code);
exception when unique_violation then raise exception 'Số quà % đã có người nhận là của mình, kiểm tra lại nhé', p_tag;
end $$;

-- balanced draw: never more than half the room in one colour
create function public.spin_color(p_code text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code); v_color text; n_red int; n_green int; cap int;
begin
  perform pg_advisory_xact_lock(7101);
  select color into v_color from public.players where id = v_id;
  if v_color is not null then return v_color; end if;
  select count(*) filter (where color = 'red'), count(*) filter (where color = 'green') into n_red, n_green from public.players;
  cap := ceil((select max_players from public.settings) / 2.0);
  v_color := case when n_red >= cap then 'green' when n_green >= cap then 'red' when random() < 0.5 then 'red' else 'green' end;
  update public.players set color = v_color where id = v_id;
  return v_color;
end $$;

create function public.save_wish(p_code text, p_to int, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  if nullif(btrim(p_body), '') is null then
    delete from public.wishes where from_id = v_id and to_id = p_to;
  else
    insert into public.wishes (from_id, to_id, body) values (v_id, p_to, btrim(p_body))
    on conflict (from_id, to_id) do update set body = excluded.body, updated_at = now();
  end if;
end $$;

create function public.my_sent(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(to_id, body), '{}'::jsonb) from public.wishes where from_id = public._me(p_code);
$$;

-- the secret part: wishes to me stay sealed until the party starts
create function public.my_inbox(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when now() < s.party_at
    then jsonb_build_object('locked', true, 'count', (select count(*) from public.wishes where to_id = public._me(p_code)))
    else jsonb_build_object('locked', false, 'wishes', coalesce((
      select jsonb_agg(jsonb_build_object('from', w.from_id, 'body', w.body) order by w.from_id)
      from public.wishes w where w.to_id = public._me(p_code)), '[]'::jsonb))
  end
  from public.settings s;
$$;

-- one-shot gift draw at the party: gifts are numbered 1..N on the table, nobody gets the number they put down
create function public.draw_gifts(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare ids smallint[]; own smallint[]; perm int[]; n int; ok boolean; tries int := 0;
begin
  perform public._me(p_code);
  if now() < (select party_at from public.settings) then raise exception 'Chưa tới giờ bốc quà'; end if;
  perform pg_advisory_xact_lock(7102);
  if exists (select 1 from public.players where gets_tag is not null) then return; end if;
  select array_agg(id order by id), array_agg(gift_tag order by id) into ids, own from public.players;
  n := coalesce(array_length(ids, 1), 0);
  if n < 2 then raise exception 'Cần ít nhất 2 người để bốc quà'; end if;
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

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.state(), public.join_game(int, text, jsonb), public.login(text),
  public.save_profile(text, text, jsonb), public.save_gift(text, boolean, int), public.spin_color(text),
  public.save_wish(text, int, text), public.my_sent(text), public.my_inbox(text), public.draw_gifts(text)
  to anon, authenticated;
