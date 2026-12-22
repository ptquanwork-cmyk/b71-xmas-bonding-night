-- Guess who: three fun facts per person, shown without a name; everyone gets one guess per person.
create table public.facts (
  player_id smallint primary key references public.players(id) on delete cascade,
  card uuid not null unique default gen_random_uuid(),   -- the only id players see before guessing
  items text[] not null check (array_length(items, 1) = 3)
);
create table public.guesses (
  player_id smallint not null references public.players(id) on delete cascade,
  owner_id smallint not null references public.facts(player_id) on delete cascade,
  guess_id smallint not null,
  primary key (player_id, owner_id),
  check (player_id <> owner_id)
);
alter table public.facts enable row level security;
alter table public.guesses enable row level security;
revoke all on public.facts, public.guesses from anon, authenticated;

create function public.save_facts(p_code text, p_items text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code); v text[];
begin
  select array_agg(btrim(x) order by n) into v from unnest(p_items) with ordinality u(x, n)
    where char_length(btrim(x)) between 1 and 140;
  if coalesce(array_length(p_items, 1), 0) <> 3 or coalesce(array_length(v, 1), 0) <> 3 then
    raise exception 'Write all 3 fun facts, up to 140 characters each · Viết đủ 3 fun fact, mỗi cái tối đa 140 ký tự';
  end if;
  insert into public.facts (player_id, items) values (v_id, v)
  on conflict (player_id) do update set items = excluded.items;
end $$;

-- the owner is only revealed on cards I have already guessed
create function public.fun_facts(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  return jsonb_build_object(
    'mine', (select items from public.facts where player_id = v_id),
    'right', (select count(*) from public.guesses where owner_id = v_id and guess_id = owner_id),
    'total', (select count(*) from public.guesses where owner_id = v_id),
    'cards', coalesce((select jsonb_agg(jsonb_build_object('card', f.card, 'items', f.items, 'guess', g.guess_id,
        'owner', case when g.guess_id is not null then f.player_id end) order by f.card)
      from public.facts f left join public.guesses g on g.owner_id = f.player_id and g.player_id = v_id
      where f.player_id <> v_id), '[]'::jsonb));
end $$;

create function public.guess_facts(p_code text, p_card uuid, p_guess int) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  if p_guess = v_id or not exists (select 1 from public.players where id = p_guess) then
    raise exception 'Pick someone from the list · Chọn một người trong danh sách';
  end if;
  insert into public.guesses (player_id, owner_id, guess_id)
    select v_id, player_id, p_guess from public.facts where card = p_card and player_id <> v_id
    on conflict do nothing;   -- first guess counts
end $$;

-- delete my own character; my wish, fun facts and guesses go with it
create function public.delete_me(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  delete from public.players where id = v_id;
end $$;

revoke execute on function public.save_facts(text, text[]), public.fun_facts(text), public.guess_facts(text, uuid, int), public.delete_me(text) from public;
grant execute on function public.save_facts(text, text[]), public.fun_facts(text), public.guess_facts(text, uuid, int), public.delete_me(text) to anon, authenticated;
