-- =====================================================================
--  BLOCCO NOTE condiviso (tutto lo staff vede e scrive le stesse note)
--  Da eseguire DOPO 01, 02 e 03 (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

create table if not exists public.blocco_note (
  id            uuid primary key default gen_random_uuid(),
  titolo        text,
  testo         text,
  colore        text not null default 'bianco',
  fissata       boolean not null default false,
  creato_da     uuid,
  creato_il     timestamptz not null default now(),
  modificato_da uuid,
  modificato_il timestamptz
);

-- chi ha scritto / modificato (stessa firma delle prenotazioni) e storico
drop trigger if exists firma on public.blocco_note;
create trigger firma before insert or update on public.blocco_note
  for each row execute function public.firma_record();
drop trigger if exists storico on public.blocco_note;
create trigger storico after insert or update or delete on public.blocco_note
  for each row execute function public.registra_storico();

-- solo gli utenti approvati
alter table public.blocco_note enable row level security;
drop policy if exists "attivi blocco note" on public.blocco_note;
create policy "attivi blocco note" on public.blocco_note for all to authenticated
  using (public.sono_attivo()) with check (public.sono_attivo());

-- tempo reale
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'blocco_note') then
    alter publication supabase_realtime add table public.blocco_note;
  end if;
end $$;

-- cestino: anche le note del blocco cancellate si possono recuperare
create or replace function public.cestino()
returns table (id bigint, quando timestamptz, utente uuid, utente_nome text, tabella text, prima jsonb)
language sql stable security definer set search_path = public as $$
  select s.id, s.quando, s.utente, s.utente_nome, s.tabella, s.prima
  from storico s
  where public.sono_attivo()
    and s.azione = 'cancellata'
    and s.tabella in ('prenotazioni', 'agenda', 'blocco_note')
    and s.quando > now() - interval '90 days'
    and not (s.tabella = 'prenotazioni' and exists (select 1 from prenotazioni p where p.id::text = s.record_id))
    and not (s.tabella = 'agenda' and exists (select 1 from agenda a where a.id::text = s.record_id))
    and not (s.tabella = 'blocco_note' and exists (select 1 from blocco_note b where b.id::text = s.record_id))
  order by s.quando desc
  limit 300;
$$;

create or replace function public.ripristina(sid bigint) returns void
language plpgsql security definer set search_path = public as $$
declare s storico%rowtype;
begin
  if not public.sono_attivo() then raise exception 'Non autorizzato'; end if;
  select * into s from storico where storico.id = sid and azione = 'cancellata';
  if not found then raise exception 'Elemento non trovato nel cestino'; end if;
  perform set_config('baita.ripristino', '1', true);
  if s.tabella = 'prenotazioni' then
    insert into prenotazioni select * from jsonb_populate_record(null::prenotazioni, s.prima);
  elsif s.tabella = 'agenda' then
    insert into agenda select * from jsonb_populate_record(null::agenda, s.prima);
  elsif s.tabella = 'blocco_note' then
    insert into blocco_note select * from jsonb_populate_record(null::blocco_note, s.prima);
  else
    raise exception 'Non ripristinabile';
  end if;
  perform set_config('baita.ripristino', '0', true);
exception when unique_violation then
  raise exception 'Già ripristinata';
end $$;

revoke execute on function public.cestino(), public.ripristina(bigint) from anon, public;
grant execute on function public.cestino(), public.ripristina(bigint) to authenticated;
