-- =====================================================================
--  CESTINO: eliminare per sempre (solo il titolare)
--  Toglie dal cestino una prenotazione o nota cancellata, con tutte le sue
--  copie nello storico (nome, telefono, testo...). NON si può annullare.
--  Nello storico resta solo una riga "eliminata per sempre", con chi e quando.
--  Da eseguire DOPO gli altri file (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

create or replace function public.elimina_per_sempre(sid bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  s storico%rowtype;
  viva boolean;
begin
  if not (public.sono_attivo() and public.sono_titolare()) then
    raise exception 'Solo il titolare può eliminare per sempre';
  end if;
  select * into s from storico
   where storico.id = sid and azione = 'cancellata' and tabella in ('prenotazioni', 'agenda', 'blocco_note')
   for update;
  if not found then raise exception 'Elemento non trovato nel cestino'; end if;

  -- se nel frattempo qualcuno l'ha ripristinata, non si tocca
  if s.tabella = 'prenotazioni' then
    select exists (select 1 from prenotazioni where id::text = s.record_id) into viva;
  elsif s.tabella = 'agenda' then
    select exists (select 1 from agenda where id::text = s.record_id) into viva;
  else
    select exists (select 1 from blocco_note where id::text = s.record_id) into viva;
  end if;
  if viva then raise exception 'È stata ripristinata: non è più nel cestino'; end if;

  delete from storico where tabella = s.tabella and record_id = s.record_id;
  insert into storico (utente, utente_nome, azione, tabella, record_id)
  values (auth.uid(), (select nome from profili where id = auth.uid()), 'eliminata per sempre', s.tabella, s.record_id);
end $$;

revoke execute on function public.elimina_per_sempre(bigint) from anon, public;
grant execute on function public.elimina_per_sempre(bigint) to authenticated;

-- fa vedere subito la funzione nuova all'app
notify pgrst, 'reload schema';
