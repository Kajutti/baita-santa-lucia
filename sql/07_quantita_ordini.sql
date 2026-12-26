-- =====================================================================
--  ORDINI: fornitore di ogni articolo e registro di quanto è stato ordinato
--  Ogni volta che si mette la V verde si scrive la quantità (es. "10 kg")
--  e il fornitore: resta un registro con data, quantità, fornitore e chi.
--  Da eseguire DOPO 05_ordini.sql (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

-- fornitore abituale dell'articolo
alter table public.ordini add column if not exists fornitore text;

-- registro: una riga per ogni volta che l'articolo è stato ordinato
create table if not exists public.ordini_fatti (
  id          uuid primary key default gen_random_uuid(),
  ordine_id   uuid not null references public.ordini(id) on delete cascade,
  quantita    text,
  fornitore   text,
  ordinato_da uuid default auth.uid(),
  ordinato_il timestamptz not null default now()
);
create index if not exists ordini_fatti_ordine on public.ordini_fatti (ordine_id, ordinato_il desc);

-- chi l'ha scritto e quando non si possono falsificare
create or replace function public.firma_ordine_fatto() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.ordinato_da := auth.uid();
    new.ordinato_il := now();
  else
    new.ordinato_da := old.ordinato_da;
    new.ordinato_il := old.ordinato_il;
  end if;
  return new;
end $$;
drop trigger if exists firma on public.ordini_fatti;
create trigger firma before insert or update on public.ordini_fatti
  for each row execute function public.firma_ordine_fatto();

-- stesse regole degli ordini: ognuno la sua lista, il titolare tutte, il cameriere niente
alter table public.ordini_fatti enable row level security;
drop policy if exists "ordini fatti admin" on public.ordini_fatti;
create policy "ordini fatti admin" on public.ordini_fatti for all to authenticated
  using (exists (select 1 from public.ordini o where o.id = ordine_id
                 and public.sono_admin() and (o.lista_di = auth.uid() or public.sono_titolare())))
  with check (exists (select 1 from public.ordini o where o.id = ordine_id
                 and public.sono_admin() and (o.lista_di = auth.uid() or public.sono_titolare())));

grant select, insert, update, delete on public.ordini_fatti to authenticated;
grant select, insert, update, delete on public.ordini to authenticated;

-- tempo reale
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'ordini_fatti') then
    alter publication supabase_realtime add table public.ordini_fatti;
  end if;
end $$;

notify pgrst, 'reload schema';
