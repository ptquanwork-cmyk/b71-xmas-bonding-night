-- Deleting a character must not break wishes that involve other people.
create or replace function public.delete_me(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id smallint := public._me(p_code);
begin
  if exists (select 1 from public.wishes where opened_at is not null and v_id in (from_id, to_id)) then
    raise exception 'Your wish has been opened, so you can''t delete now · Lời chúc đã được mở nên không xoá được nữa';
  end if;
  -- someone already drew this person: keep the name on the seat so their wish can't reach a stranger
  update public.seats t set name = p.full_name from public.players p
    where p.id = v_id and t.id = v_id and t.name is null
      and exists (select 1 from public.seats s join public.players w on w.id = s.id where s.wish_to = v_id and w.wish_spun);
  delete from public.players where id = v_id;
end $$;
