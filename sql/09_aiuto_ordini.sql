-- =====================================================================
--  AIUTO CUOCO: nuovo ruolo "ordini"
--  - vede SOLO la lista ordini del titolare (Claudio), niente prenotazioni
--  - può aggiungere articoli, mettere la X rossa / V verde, scrivere quantità
--  - NON può cancellare, rinominare, cambiare categorie o fornitore
--  - ogni sua azione finisce nel "registro aiuto", visibile solo al titolare
--  Da eseguire DOPO 05, 07 e 08 (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

-- il nuovo ruolo
alter table public.profili drop constraint if exists profili_ruolo_check;
alter table public.profili add constraint profili_ruolo_check check (ruolo in ('admin','utente','ordini'));

-- chi ha il ruolo "ordini" NON vede prenotazioni, agenda, blocco note
create or replace function public.sono_attivo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profili where id = auth.uid() and stato = 'attivo' and ruolo in ('admin','utente'));
$$;

create or replace function public.sono_aiuto_ordini() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profili where id = auth.uid() and stato = 'attivo' and ruolo = 'ordini');
$$;

create or replace function public.titolare_id() returns uuid
language sql stable security definer set search_path = public as $$
  select id from profili where ruolo = 'admin' and stato = 'attivo' order by creato_il, id limit 1;
$$;
revoke execute on function public.sono_aiuto_ordini(), public.titolare_id() from anon, public;
grant execute on function public.sono_aiuto_ordini(), public.titolare_id() to authenticated;

-- l'aiuto vede il nome del titolare
drop policy if exists "aiuto vede titolare" on public.profili;
create policy "aiuto vede titolare" on public.profili for select to authenticated
  using (public.sono_aiuto_ordini() and id = public.titolare_id());

-- ORDINI: vede e aggiunge nella lista del titolare, può cambiare solo X/V
drop policy if exists "aiuto legge ordini" on public.ordini;
create policy "aiuto legge ordini" on public.ordini for select to authenticated
  using (public.sono_aiuto_ordini() and lista_di = public.titolare_id());
drop policy if exists "aiuto aggiunge ordini" on public.ordini;
create policy "aiuto aggiunge ordini" on public.ordini for insert to authenticated
  with check (public.sono_aiuto_ordini() and lista_di = public.titolare_id());
drop policy if exists "aiuto segna ordini" on public.ordini;
create policy "aiuto segna ordini" on public.ordini for update to authenticated
  using (public.sono_aiuto_ordini() and lista_di = public.titolare_id())
  with check (public.sono_aiuto_ordini() and lista_di = public.titolare_id());
-- (nessuna regola di cancellazione per l'aiuto: non può cancellare)

create or replace function public.blocca_modifiche_aiuto() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.sono_aiuto_ordini() and (
       new.articolo is distinct from old.articolo or new.fornitore is distinct from old.fornitore
    or new.categoria_id is distinct from old.categoria_id or new.lista_di is distinct from old.lista_di) then
    raise exception 'L''aiuto cuoco può solo segnare da ordinare / ordinato';
  end if;
  return new;
end $$;
drop trigger if exists blocca_aiuto on public.ordini;
create trigger blocca_aiuto before update on public.ordini
  for each row execute function public.blocca_modifiche_aiuto();

-- CATEGORIE: le vede (per scegliere dove mettere un articolo nuovo), non le tocca
drop policy if exists "aiuto legge categorie" on public.ordini_categorie;
create policy "aiuto legge categorie" on public.ordini_categorie for select to authenticated
  using (public.sono_aiuto_ordini() and lista_di = public.titolare_id());

-- REGISTRO QUANTITÀ: può scrivere quanto ha ordinato, non cancellare
drop policy if exists "aiuto legge fatti" on public.ordini_fatti;
create policy "aiuto legge fatti" on public.ordini_fatti for select to authenticated
  using (public.sono_aiuto_ordini() and exists (select 1 from ordini o where o.id = ordine_id and o.lista_di = public.titolare_id()));
drop policy if exists "aiuto scrive fatti" on public.ordini_fatti;
create policy "aiuto scrive fatti" on public.ordini_fatti for insert to authenticated
  with check (public.sono_aiuto_ordini() and exists (select 1 from ordini o where o.id = ordine_id and o.lista_di = public.titolare_id()));

-- REGISTRO DELL'AIUTO: tutto quello che fa, visibile solo al titolare
create table if not exists public.registro_aiuto (
  id          bigserial primary key,
  quando      timestamptz not null default now(),
  utente      uuid,
  utente_nome text,
  azione      text not null,
  articolo    text,
  dettagli    text
);
create index if not exists registro_aiuto_quando on public.registro_aiuto (quando desc);
alter table public.registro_aiuto enable row level security;
drop policy if exists "titolare legge registro aiuto" on public.registro_aiuto;
create policy "titolare legge registro aiuto" on public.registro_aiuto for select to authenticated
  using (public.sono_titolare());
grant select on public.registro_aiuto to authenticated;

create or replace function public.traccia_aiuto() returns trigger
language plpgsql security definer set search_path = public as $$
declare n text; art text;
begin
  if not public.sono_aiuto_ordini() then return new; end if;
  select nome into n from profili where id = auth.uid();
  if tg_table_name = 'ordini' then
    if tg_op = 'INSERT' then
      insert into registro_aiuto (utente, utente_nome, azione, articolo) values (auth.uid(), n, 'ha aggiunto l''articolo', new.articolo);
    elsif new.stato is distinct from old.stato then
      insert into registro_aiuto (utente, utente_nome, azione, articolo)
      values (auth.uid(), n, case new.stato when 'da_ordinare' then 'ha segnato da ordinare (X rossa)'
                                            when 'ordinato' then 'ha segnato ordinato (V verde)'
                                            else 'ha tolto il segno' end, new.articolo);
    end if;
  else
    select articolo into art from ordini where id = new.ordine_id;
    insert into registro_aiuto (utente, utente_nome, azione, articolo, dettagli)
    values (auth.uid(), n, 'ha registrato quanto ha ordinato', art,
            nullif(concat_ws(' · ', new.quantita, new.fornitore), ''));
  end if;
  return new;
end $$;
drop trigger if exists traccia_aiuto on public.ordini;
create trigger traccia_aiuto after insert or update on public.ordini
  for each row execute function public.traccia_aiuto();
drop trigger if exists traccia_aiuto on public.ordini_fatti;
create trigger traccia_aiuto after insert on public.ordini_fatti
  for each row execute function public.traccia_aiuto();

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'registro_aiuto') then
    alter publication supabase_realtime add table public.registro_aiuto;
  end if;
end $$;

notify pgrst, 'reload schema';
