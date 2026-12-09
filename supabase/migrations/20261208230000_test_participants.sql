-- ACE7 | Participantes avulsos de homologação
-- Dados isolados: não criam atletas, inscrições, partidas oficiais ou lançamentos de Elo.
create table if not exists public.ace7_tournament_test_participants (
  id uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.ace7_tournaments(id) on delete cascade,
  category_id uuid null references public.ace7_categories(id) on delete cascade,
  display_name text not null check (char_length(trim(display_name)) between 2 and 100),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists ace7_test_participants_tournament_idx
  on public.ace7_tournament_test_participants(tournament_id, category_id, created_at);
alter table public.ace7_tournament_test_participants enable row level security;
revoke all on public.ace7_tournament_test_participants from anon, authenticated;

create or replace function public.ace7_organizer_list_test_participants(p_tournament_id uuid)
returns table(id uuid, tournament_id uuid, category_id uuid, display_name text, created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if auth.uid() is null or not exists (
    select 1 from ace7_tournaments t
    join organizer_profiles op on op.id=t.organizer_id
    where t.id=p_tournament_id and op.owner_user_id=auth.uid()
  ) then raise exception 'Acesso não autorizado a este torneio.'; end if;
  return query select p.id,p.tournament_id,p.category_id,p.display_name,p.created_at
    from ace7_tournament_test_participants p
    where p.tournament_id=p_tournament_id order by p.created_at,p.display_name;
end $$;

create or replace function public.ace7_organizer_add_test_participant(
  p_tournament_id uuid, p_display_name text, p_category_id uuid default null
) returns uuid
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from ace7_tournaments t
    join organizer_profiles op on op.id=t.organizer_id
    where t.id=p_tournament_id and op.owner_user_id=auth.uid() and t.status='draft'
  ) then raise exception 'Apenas o organizador pode incluir participantes de teste em torneio em rascunho.'; end if;
  if p_category_id is not null and not exists (
    select 1 from ace7_categories c where c.id=p_category_id and c.tournament_id=p_tournament_id
  ) then raise exception 'A categoria não pertence a este torneio.'; end if;
  insert into ace7_tournament_test_participants(tournament_id,category_id,display_name,created_by)
  values(p_tournament_id,p_category_id,trim(p_display_name),auth.uid()) returning id into v_id;
  return v_id;
end $$;

create or replace function public.ace7_organizer_delete_test_participant(p_participant_id uuid)
returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  delete from ace7_tournament_test_participants p
  using ace7_tournaments t, organizer_profiles op
  where p.id=p_participant_id and t.id=p.tournament_id
    and op.id=t.organizer_id and op.owner_user_id=auth.uid() and t.status='draft';
  if not found then raise exception 'Participante não encontrado ou acesso não autorizado.'; end if;
  return true;
end $$;

revoke all on function public.ace7_organizer_list_test_participants(uuid) from public;
revoke all on function public.ace7_organizer_add_test_participant(uuid,text,uuid) from public;
revoke all on function public.ace7_organizer_delete_test_participant(uuid) from public;
grant execute on function public.ace7_organizer_list_test_participants(uuid) to authenticated;
grant execute on function public.ace7_organizer_add_test_participant(uuid,text,uuid) to authenticated;
grant execute on function public.ace7_organizer_delete_test_participant(uuid) to authenticated;
