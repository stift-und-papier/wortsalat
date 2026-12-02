-- Einheiten und Reihenfolge je Klasse (Jazz 2026-12-02).
-- Einheit = benannte Gruppe zugeteilter Pakete einer Klasse (z. B. „Vorbereitung Klassenarbeit“).
-- Reihenfolge und Einheit hängen an (Klasse, Paket), nicht an der Zuteilung: neu zuteilen oder einzelne Kinder ändern sie nicht.
-- Bei den Kindern: laufende Hausaufgaben oben, dann Pakete ohne Einheit (nie sortierte = neu zugeteilte zuerst), dann die Einheiten.

create table public.einheiten (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users (id) on delete cascade,
  klasse_id uuid not null references public.klassen (id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 60),
  position integer not null default 0,
  erstellt_am timestamptz not null default now(),
  unique (id, klasse_id) -- Ziel des Fremdschlüssels unten: Einheit und Paket-Platz gehören zur selben Klasse
);
create index on public.einheiten (klasse_id);
alter table public.einheiten enable row level security;
revoke all on public.einheiten from anon;
create policy "Lehrkraft: Einheiten eigener Klassen" on public.einheiten
  for all to authenticated
  using (owner = (select auth.uid()))
  with check (
    owner = (select auth.uid())
    and exists (select 1 from public.klassen k where k.id = klasse_id and k.owner = (select auth.uid()))
  );

create table public.klassen_reihenfolge (
  klasse_id uuid not null references public.klassen (id) on delete cascade,
  paket_id uuid not null references public.pakete (id) on delete cascade,
  owner uuid not null default auth.uid() references auth.users (id) on delete cascade,
  einheit_id uuid,
  position integer not null default 0,
  primary key (klasse_id, paket_id),
  -- Einheit löschen: das Paket bleibt zugeteilt, steht dann ohne Einheit
  foreign key (einheit_id, klasse_id) references public.einheiten (id, klasse_id) on delete set null (einheit_id)
);
create index on public.klassen_reihenfolge (einheit_id);
alter table public.klassen_reihenfolge enable row level security;
revoke all on public.klassen_reihenfolge from anon;
create policy "Lehrkraft: Reihenfolge eigener Klassen" on public.klassen_reihenfolge
  for all to authenticated
  using (owner = (select auth.uid()))
  with check (
    owner = (select auth.uid())
    and exists (select 1 from public.klassen k where k.id = klasse_id and k.owner = (select auth.uid()))
    and exists (select 1 from public.pakete p where p.id = paket_id and p.owner = (select auth.uid()))
  );

-- Wie 20261118190000_hausaufgaben_schueler.sql, dazu je Paket „einheit“ ({id, name} oder null) und die Reihenfolge der Lehrkraft.
create or replace function public.schueler_start(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_s public.schueler := public.schueler_zum_token(p_token);
  v_heute date := public.berlin_tag(now());
begin
  return jsonb_build_object(
    'pseudonym', v_s.pseudonym,
    'leseschrift', v_s.leseschrift,
    'figur', v_s.figur,
    'formate_geuebt', coalesce((
      select jsonb_agg(distinct a.typ) from public.versuche v join public.aufgaben a on a.id = v.aufgabe_id
      where v.schueler_id = v_s.id
    ), '[]'::jsonb),
    'pakete', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'titel', p.titel,
          'beschreibung', p.beschreibung,
          'einheit', case when r.einheit_id is not null then jsonb_build_object('id', r.einheit_id, 'name', r.einheit_name) end,
          'hausaufgabe', case when h.frist is not null then jsonb_build_object('frist', h.frist, 'versuche', h.versuche, 'vorbei', h.frist <= now()) end,
          'aufgaben', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'id', a.id,
                'typ', a.typ,
                'titel', a.titel,
                'anweisung', a.anweisung,
                'farbig', a.farbig,
                'hinweis', a.hinweis,
                'stufe', a.stufe,
                -- Übungen holen ihre Runden über uebung_starten
                'inhalt', case when public.ist_uebung(a) then null else a.inhalt end,
                'uebung', public.ist_uebung(a),
                'monster', a.monster,
                'versuche', (select count(*) from public.versuche v where v.schueler_id = v_s.id and v.aufgabe_id = a.id),
                'geloest', exists (select 1 from public.versuche v where v.schueler_id = v_s.id and v.aufgabe_id = a.id and v.richtig),
                'loesung_angesehen', exists (select 1 from public.loesung_angesehen l where l.schueler_id = v_s.id and l.aufgabe_id = a.id),
                'befreundet', public.befreundet(v_s.id, a.id),
                'angefangen', o.offen,
                'versuche_uebrig', case when public.ist_uebung(a) and h.frist > now() and h.versuche is not null
                                        then greatest(h.versuche - public.hausaufgabe_versuche(v_s.id, a.id, h.ab), 0) end,
                'gesperrt', public.ist_uebung(a) and h.frist is not null and not o.offen
                            and (h.frist <= now() or (h.versuche is not null and public.hausaufgabe_versuche(v_s.id, a.id, h.ab) >= h.versuche)),
                -- Tagesregel nur ohne Hausaufgabe
                'morgen', h.frist is null and not o.offen
                          and coalesce((select max(d.frei_ab) from public.durchgaenge d
                                        where d.schueler_id = v_s.id and d.aufgabe_id = a.id and d.fertig_am is not null) > v_heute, false)
              )
              order by pa.position, a.titel
            )
            from public.paket_aufgaben pa
            join public.aufgaben a on a.id = pa.aufgabe_id
            cross join lateral (
              select exists (select 1 from public.durchgaenge d where d.schueler_id = v_s.id and d.aufgabe_id = a.id and d.fertig_am is null) as offen
            ) o
            where pa.paket_id = p.id and a.id in (select public.sichtbare_aufgaben(v_s, p.id))
          ), '[]'::jsonb)
        )
        order by case when h.frist > now() then h.frist end nulls last,
                 r.einheit_id is not null, r.einheit_pos, r.einheit_erstellt,
                 r.position nulls first, z.zugewiesen desc
      )
      from public.pakete p
      join lateral (
        select max(zw.erstellt_am) as zugewiesen
        from public.zuweisungen_fuer(v_s) zw
        where zw.paket_id = p.id
      ) z on z.zugewiesen is not null
      left join lateral public.hausaufgabe_stand(v_s, p.id) h on true
      left join lateral (
        select kr.einheit_id, kr.position, e.name as einheit_name, e.position as einheit_pos, e.erstellt_am as einheit_erstellt
        from public.klassen_reihenfolge kr
        left join public.einheiten e on e.id = kr.einheit_id
        where kr.klasse_id = v_s.klasse_id and kr.paket_id = p.id
      ) r on true
      where not p.archiviert
        and (h.frist is null or h.frist > now() or exists (
          select 1 from public.durchgaenge d join public.paket_aufgaben pa on pa.aufgabe_id = d.aufgabe_id and pa.paket_id = p.id
          where d.schueler_id = v_s.id and d.fertig_am is null
        ))
    ), '[]'::jsonb)
  );
end
$$;
