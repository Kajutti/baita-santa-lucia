-- =====================================================================
--  BAITA SANTA LUCIA - "Password dimenticata"
--  Da eseguire UNA VOLTA in Supabase: SQL Editor -> New query -> incolla tutto -> Run
--
--  Come funziona: l'app fa mandare a Supabase un link alla mail del ristorante.
--  Chi apre quel link può scegliere una nuova password per un utente dell'app.
--  Non cancella e non modifica prenotazioni, utenti o ruoli.
-- =====================================================================

-- La mail del ristorante serve solo a ricevere il link: non diventa un utente dell'app.
-- (Per il resto la funzione è identica a quella di 01_database.sql.)
create or replace function public.crea_profilo() returns trigger
language plpgsql security definer set search_path = public as $$
declare primo boolean;
begin
  if lower(new.email) = 'baitasantalucia@gmail.com' then return new; end if;
  select not exists (select 1 from profili) into primo;
  insert into profili (id, nome, email, ruolo, stato)
  values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data->>'nome'), ''), split_part(new.email, '@', 1)),
    new.email,
    case when primo then 'admin' else 'utente' end,
    case when primo then 'attivo' else 'in_attesa' end
  );
  return new;
end $$;

-- Vero solo per chi è entrato DAL LINK arrivato alla mail del ristorante, da meno di un'ora.
-- Non basta la mail: le registrazioni non vengono confermate, quindi chiunque potrebbe
-- registrarsi con quell'indirizzo e una password sua. Per questo si controlla anche il metodo (amr).
create or replace function public.da_mail_ristorante() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(lower(auth.jwt()->>'email') = 'baitasantalucia@gmail.com', false)
    and exists (
      select 1
      from jsonb_array_elements(
        case when jsonb_typeof(auth.jwt()->'amr') = 'array' then auth.jwt()->'amr' else '[]'::jsonb end) a
      where a->>'method' in ('otp', 'magiclink', 'recovery')
        and (a->>'timestamp')::numeric > extract(epoch from now()) - 3600
    );
$$;

-- Elenco degli utenti tra cui scegliere
create or replace function public.utenti_recupero() returns table (id uuid, nome text, email text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.da_mail_ristorante() then raise exception 'Link non valido o scaduto'; end if;
  return query select p.id, p.nome, p.email from public.profili p where p.stato <> 'disattivato' order by p.nome;
end $$;

-- Cambia la password dell'utente scelto e lo scrive nello storico (senza la password)
create or replace function public.reimposta_password(utente_id uuid, nuova text) returns void
language plpgsql security definer set search_path = '' as $$
declare n text;
begin
  if not public.da_mail_ristorante() then raise exception 'Link non valido o scaduto'; end if;
  if nuova is null or length(nuova) < 6 then raise exception 'Password should be at least 6 characters'; end if;
  if octet_length(nuova) > 72 then raise exception 'La password è troppo lunga.'; end if;
  select p.nome into n from public.profili p where p.id = utente_id and p.stato <> 'disattivato';
  if not found then raise exception 'Utente non trovato'; end if;
  update auth.users
     set encrypted_password = extensions.crypt(nuova, extensions.gen_salt('bf', 10)), updated_at = now()
   where auth.users.id = utente_id;
  insert into public.storico (utente, utente_nome, azione, tabella, record_id, dopo)
  values (null, 'Mail del ristorante', 'modificata', 'password', utente_id::text, jsonb_build_object('nome', n));
end $$;

revoke execute on function public.crea_profilo(), public.da_mail_ristorante(),
  public.utenti_recupero(), public.reimposta_password(uuid, text) from anon, authenticated, public;
grant execute on function public.utenti_recupero(), public.reimposta_password(uuid, text) to authenticated;
