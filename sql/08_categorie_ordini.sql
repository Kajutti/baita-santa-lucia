-- =====================================================================
--  ORDINI: categorie libere (es. Verdure, Carne, Detersivi...)
--  Ogni lista ha le sue categorie; si creano, rinominano ed eliminano dall'app.
--  Da eseguire DOPO 05 e 07 (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

create table if not exists public.ordini_categorie (
  id            uuid primary key default gen_random_uuid(),
  lista_di      uuid not null references public.profili(id) on delete cascade,
  nome          text not null,
  creato_da     uuid,
  creato_il     timestamptz not null default now(),
  modificato_da uuid,
  modificato_il timestamptz
);
create index if not exists ordini_categorie_lista on public.ordini_categorie (lista_di);

drop trigger if exists firma on public.ordini_categorie;
create trigger firma before insert or update on public.ordini_categorie
  for each row execute function public.firma_record();

-- l'articolo può stare in una categoria; se la categoria viene eliminata torna "senza categoria"
alter table public.ordini add column if not exists categoria_id uuid
  references public.ordini_categorie(id) on delete set null;

-- stesse regole degli ordini: ognuno le sue, il titolare tutte, il cameriere niente
alter table public.ordini_categorie enable row level security;
drop policy if exists "categorie ordini admin" on public.ordini_categorie;
create policy "categorie ordini admin" on public.ordini_categorie for all to authenticated
  using (public.sono_admin() and (lista_di = auth.uid() or public.sono_titolare()))
  with check (public.sono_admin() and (lista_di = auth.uid() or public.sono_titolare()));

grant select, insert, update, delete on public.ordini_categorie to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'ordini_categorie') then
    alter publication supabase_realtime add table public.ordini_categorie;
  end if;
end $$;

notify pgrst, 'reload schema';
