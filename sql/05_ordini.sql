-- =====================================================================
--  ORDINI: lista della spesa/ordini personale per ogni admin
--  - ogni admin ha la sua lista (es. Claudio, Annelise)
--  - il titolare (il primo admin registrato) vede e modifica tutte le liste
--  - gli utenti normali (cameriere) non vedono niente
--  Da eseguire DOPO gli altri file (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

create table if not exists public.ordini (
  id            uuid primary key default gen_random_uuid(),
  lista_di      uuid not null references public.profili(id) on delete cascade,
  articolo      text not null,
  stato         text not null default 'niente' check (stato in ('niente','da_ordinare','ordinato')),
  stato_da      uuid,
  stato_il      timestamptz,
  creato_da     uuid,
  creato_il     timestamptz not null default now(),
  modificato_da uuid,
  modificato_il timestamptz
);
create index if not exists ordini_lista on public.ordini (lista_di);

-- il titolare: il primo admin attivo registrato (Claudio)
create or replace function public.sono_titolare() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select id from profili where ruolo = 'admin' and stato = 'attivo'
                   order by creato_il, id limit 1) = auth.uid(), false);
$$;

-- chi ha scritto / modificato e chi ha cambiato lo stato (X rossa / V verde)
drop trigger if exists firma on public.ordini;
create trigger firma before insert or update on public.ordini
  for each row execute function public.firma_record();

create or replace function public.firma_stato_ordine() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.stato is distinct from old.stato then
    new.stato_da := auth.uid();
    new.stato_il := now();
  else
    new.stato_da := old.stato_da;
    new.stato_il := old.stato_il;
  end if;
  return new;
end $$;
drop trigger if exists firma_stato on public.ordini;
create trigger firma_stato before insert or update on public.ordini
  for each row execute function public.firma_stato_ordine();

-- sicurezza: solo admin; ognuno la sua lista, il titolare tutte
alter table public.ordini enable row level security;
drop policy if exists "ordini admin" on public.ordini;
create policy "ordini admin" on public.ordini for all to authenticated
  using (public.sono_admin() and (lista_di = auth.uid() or public.sono_titolare()))
  with check (public.sono_admin() and (lista_di = auth.uid() or public.sono_titolare()));

-- serve all'app per sapere chi è il titolare
revoke execute on function public.sono_titolare() from anon, public;
grant execute on function public.sono_titolare() to authenticated;

-- tempo reale
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'ordini') then
    alter publication supabase_realtime add table public.ordini;
  end if;
end $$;
