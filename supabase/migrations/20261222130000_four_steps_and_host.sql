-- 11 seats, one wish per person, synced gift wheel, host panel.
update public.settings set max_players = 11 where id = 1;
alter table public.settings
  add column drawn_at timestamptz,
  add column host_code text not null default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

alter table public.players drop constraint players_id_check;
alter table public.players add constraint players_id_check check (id between 1 and 11);

-- A seat exists before anyone claims it: the host can pre-fill names, and it can be written to or draw a gift.
create table public.seats (
  id smallint primary key check (id between 1 and 11),
  name text check (char_length(name) between 2 and 60),
  wish_to smallint not null unique references public.seats(id),
  gets_tag smallint,
  check (wish_to <> id)
);
alter table public.seats enable row level security;
revoke all on public.seats from anon, authenticated;

-- one random circle through all seats: nobody gets themselves, everybody is written to exactly once
with o as materialized (select g as id, row_number() over (order by random()) as rn from generate_series(1, 11) g)
insert into public.seats (id, wish_to) select a.id, b.id from o a join o b on b.rn = a.rn % 11 + 1;

alter table public.players add column wish_spun boolean not null default false;
alter table public.wishes drop constraint wishes_to_id_fkey;
alter table public.wishes add constraint wishes_to_id_fkey foreign key (to_id) references public.seats(id);
alter table public.wishes add column opened_at timestamptz;

drop function public.my_sent(text);
drop function public.my_inbox(text);
drop function public.all_wishes(text);
drop function public.save_gift(text, boolean, int);
drop function public.save_wish(text, int, text);
drop function public.draw_gifts(text);

create or replace function public.state() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'party_at', s.party_at, 'now', clock_timestamp(), 'max', s.max_players, 'drawn_at', s.drawn_at,
    'seats', (select jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', coalesce(p.full_name, t.name), 'joined', p.id is not null,
        'avatar', p.avatar, 'color', p.color, 'gets_tag', t.gets_tag) order by t.id)
      from public.seats t left join public.players p on p.id = t.id))
  from public.settings s;
$$;

create function public.spin_wish(p_code text) returns int
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  update public.players set wish_spun = true where id = v_id;
  return (select wish_to from public.seats where id = v_id);
end $$;

-- only my own side: who I write to, what I wrote, and my wish once the host has opened it at the party
create function public.my_wishes(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  return jsonb_build_object(
    'to', (select t.wish_to from public.seats t join public.players p on p.id = t.id where t.id = v_id and p.wish_spun),
    'sent', (select body from public.wishes where from_id = v_id),
    'closed', exists (select 1 from public.wishes where from_id = v_id and opened_at is not null),
    'inbox', (select w.body from public.wishes w, public.settings s
              where w.to_id = v_id and w.opened_at is not null and now() >= s.party_at));
end $$;

create function public.save_wish(p_code text, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code); v_to smallint;
begin
  select t.wish_to into v_to from public.seats t join public.players p on p.id = t.id where t.id = v_id and p.wish_spun;
  if v_to is null then raise exception 'Spin first · Quay chọn người trước nhé'; end if;
  if exists (select 1 from public.wishes where from_id = v_id and opened_at is not null) then
    raise exception 'The host already opened this wish · Host đã mở lời chúc này rồi';
  end if;
  if nullif(btrim(p_body), '') is null then
    delete from public.wishes where from_id = v_id;
  else
    insert into public.wishes (from_id, to_id, body) values (v_id, v_to, btrim(p_body))
    on conflict (from_id, to_id) do update set body = excluded.body, updated_at = now();
  end if;
end $$;

-- drawn_at is a few seconds ahead so every phone has polled the result before its wheel starts
create function public.draw_gifts(p_code text, p_present int[]) returns void
language plpgsql security definer set search_path = '' as $$
declare ids int[];
begin
  perform public._me(p_code);
  if now() < (select party_at from public.settings) then raise exception 'The draw opens at the party · Chưa tới giờ bốc quà'; end if;
  perform pg_advisory_xact_lock(7102);
  if (select drawn_at from public.settings) is not null then return; end if;
  select array_agg(t.id) into ids from public.seats t left join public.players p on p.id = t.id
    where t.id = any(p_present) and coalesce(p.full_name, t.name) is not null;
  if coalesce(array_length(ids, 1), 0) < 2 then raise exception 'Need at least 2 people · Cần ít nhất 2 người'; end if;
  update public.seats t set gets_tag = r.n
    from (select id, row_number() over (order by random()) as n from unnest(ids) id) r where t.id = r.id;
  update public.settings set drawn_at = clock_timestamp() + interval '6 seconds' where id = 1;
end $$;

/* ---------- host ---------- */
create function public._host(p_code text) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.settings where host_code = upper(btrim(p_code))) then
    raise exception 'Wrong host code · Mã host không đúng';
  end if;
end $$;

create function public.host_data(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public._host(p_code);
  return (select jsonb_agg(jsonb_build_object('id', t.id, 'spun', p.color is not null,
      'wrote', exists (select 1 from public.wishes w where w.from_id = t.id),
      'has', w2.to_id is not null, 'opened', w2.opened_at is not null) order by t.id)
    from public.seats t left join public.players p on p.id = t.id left join public.wishes w2 on w2.to_id = t.id);
end $$;

-- fills the seats nobody has claimed yet, in order
create function public.host_names(p_code text, p_names text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public._host(p_code);
  update public.seats t set name = nullif(btrim(p_names[f.n]), '')
    from (select s.id, row_number() over (order by s.id) as n from public.seats s
          where not exists (select 1 from public.players p where p.id = s.id)) f
    where f.id = t.id;
end $$;

-- someone tapped the wrong name: free the seat (their own unread wish goes with it)
create function public.host_release(p_code text, p_seat int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public._host(p_code);
  update public.seats t set name = p.full_name from public.players p where p.id = t.id and t.id = p_seat and t.name is null;
  delete from public.players where id = p_seat;
end $$;

create function public.host_open(p_code text, p_seat int) returns text
language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  perform public._host(p_code);
  if now() < (select party_at from public.settings) then raise exception 'Wishes open at the party · Lời chúc mở vào giờ tiệc'; end if;
  update public.wishes set opened_at = coalesce(opened_at, now()) where to_id = p_seat returning body into v;
  return v;
end $$;

create function public.host_reset_draw(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public._host(p_code);
  update public.seats set gets_tag = null where gets_tag is not null;
  update public.settings set drawn_at = null where id = 1;
end $$;

create function public.host_export(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public._host(p_code);
  return (select jsonb_agg(jsonb_build_object('seat', t.id, 'name', coalesce(p.full_name, t.name), 'joined', p.id is not null,
      'color', p.color, 'to', case when p.wish_spun then coalesce(p2.full_name, t2.name, 'Seat ' || t2.id) end,
      'wish', w.body, 'gift', t.gets_tag) order by t.id)
    from public.seats t left join public.players p on p.id = t.id
    join public.seats t2 on t2.id = t.wish_to left join public.players p2 on p2.id = t2.id
    left join public.wishes w on w.from_id = t.id);
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.state(), public.join_game(int, text, jsonb), public.login(text),
  public.save_profile(text, text, jsonb), public.spin_color(text), public.spin_wish(text), public.my_wishes(text),
  public.save_wish(text, text), public.draw_gifts(text, int[]), public.host_data(text), public.host_names(text, text[]),
  public.host_release(text, int), public.host_open(text, int), public.host_reset_draw(text), public.host_export(text)
  to anon, authenticated;
