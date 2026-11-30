-- Ordner für Übungen, Erklärungen und Pakete (Jazz 2026-11-30): eine Ebene, je Liste eigene Ordner.
-- Ein Eintrag liegt in höchstens einem Ordner; Ordner löschen = Inhalt kommt zurück nach „ohne Ordner“.

create table public.ordner (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users (id) on delete cascade,
  liste text not null check (liste in ('uebungen', 'erklaerungen', 'pakete')),
  name text not null check (length(btrim(name)) between 1 and 60),
  erstellt_am timestamptz not null default now(),
  unique (owner, liste, name),
  unique (id, owner) -- Ziel der Fremdschlüssel unten: nur eigene Ordner sind erlaubt
);
alter table public.ordner enable row level security;
revoke all on public.ordner from anon;
create policy "Lehrkraft: eigene Ordner" on public.ordner
  for all to authenticated
  using (owner = (select auth.uid()))
  with check (owner = (select auth.uid()));

-- (ordner_id, owner) zeigt auf denselben Besitzer: fremde Ordner-IDs scheitern. Beim Löschen wird nur ordner_id leer.
alter table public.aufgaben add column ordner_id uuid,
  add foreign key (ordner_id, owner) references public.ordner (id, owner) on delete set null (ordner_id);
alter table public.pakete add column ordner_id uuid,
  add foreign key (ordner_id, owner) references public.ordner (id, owner) on delete set null (ordner_id);
create index on public.aufgaben (ordner_id);
create index on public.pakete (ordner_id);
grant insert (ordner_id), update (ordner_id) on public.aufgaben to authenticated;

-- Verschieben ist keine Änderung der Übung: geaendert_am bleibt, sonst beginnen angefangene Durchgänge der Kinder neu.
-- Läuft nach aufgabe_vorbereiten (Trigger feuern alphabetisch).
create function public.aufgabe_zeit_bei_ordner() returns trigger
language plpgsql set search_path = '' as $$
begin
  if (to_jsonb(new) - array['ordner_id', 'geaendert_am', 'inhalt']) = (to_jsonb(old) - array['ordner_id', 'geaendert_am', 'inhalt']) then
    new.geaendert_am := old.geaendert_am;
  end if;
  return new;
end
$$;
create trigger aufgabe_zeit_bei_ordner before update on public.aufgaben
  for each row execute function public.aufgabe_zeit_bei_ordner();
