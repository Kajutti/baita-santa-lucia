-- =====================================================================
--  NOTE SCRITTE A MANO (col dito o con la penna del tablet)
--  Aggiunge il disegno alle prenotazioni e alle note del blocco.
--  Da eseguire DOPO gli altri file (SQL Editor -> New query -> incolla -> Run)
-- =====================================================================

alter table public.prenotazioni add column if not exists disegno text;
alter table public.blocco_note  add column if not exists disegno text;

-- fa vedere subito le colonne nuove all'app
notify pgrst, 'reload schema';
