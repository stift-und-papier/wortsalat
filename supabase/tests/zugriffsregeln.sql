-- =====================================================================
-- Test der Zugriffsregeln (läuft gegen die echte Datenbank, ändert aber nichts:
-- am Ende wird absichtlich ein Fehler ausgelöst, damit ALLES rückgängig gemacht wird).
--
-- Ausführen:  npm run test:datenbank
-- Erfolg:     Fehlermeldung "ALLE TESTS BESTANDEN (n)" – n = Zahl der bestandenen Prüfblöcke.
-- Jede andere Meldung bedeutet: Ein Test ist fehlgeschlagen (die Meldung nennt den Block).
--
-- Aufbau: Testdaten als Verwalter anlegen, dann je Rolle prüfen:
--   anon (ohne Anmeldung) · Lehrkraft A · Lehrkraft B · später Schüler-Token.
-- Neue Prüfblöcke: nummerieren, bei Erfolg  n := n + 1;  bei Fehler  raise exception 'Block x.y: …'.
-- =====================================================================
do $test$
declare
  c_lk_a constant uuid := 'aaaaaaaa-0000-4000-8000-000000000001';
  c_lk_b constant uuid := 'bbbbbbbb-0000-4000-8000-000000000001';
  c_kl_a constant uuid := 'aaaaaaaa-0000-4000-8000-0000000000c1';
  c_kl_b constant uuid := 'bbbbbbbb-0000-4000-8000-0000000000c1';
  anzahl bigint;
  n integer := 0;
begin
  -- ---------- Testdaten (als Datenbank-Verwalter, umgeht die Regeln) ----------
  insert into auth.users (id, aud, role, email) values
    (c_lk_a, 'authenticated', 'authenticated', 'test-a@example.invalid'),
    (c_lk_b, 'authenticated', 'authenticated', 'test-b@example.invalid');
  -- Einstellungen legt die Datenbank beim Anlegen des Kontos selbst an (Trigger, Phase 7)
  if (select count(*) from public.einstellungen where owner in (c_lk_a, c_lk_b)) <> 2 then
    raise exception 'Block 1.0: neue Lehrkräfte bekommen keine Einstellungen';
  end if;
  update public.einstellungen set guesse_je_stufe = 3 where owner = c_lk_a;
  update public.einstellungen set guesse_je_stufe = 5 where owner = c_lk_b;
  insert into public.klassen (id, owner, name, kerncurriculum) values
    (c_kl_a, c_lk_a, 'Test 7a', 'Realschule'), (c_kl_b, c_lk_b, 'Test 7b', 'Gymnasium');
  insert into public.schueler (owner, klasse_id, pseudonym) values
    (c_lk_a, c_kl_a, 'Fuchs-01'), (c_lk_a, c_kl_a, 'Eule-02'), (c_lk_b, c_kl_b, 'Dachs-03');
  insert into public.kompetenzen (owner, code, kerncurriculum, bereich, stufe, kompetenz) values
    (c_lk_a, 'T-1', 'Realschule', 'Test', '6', 'Testkompetenz A'),
    (c_lk_b, 'T-1', 'Gymnasium', 'Test', '6', 'Testkompetenz B');
  if exists (select 1 from public.schueler where owner in (c_lk_a, c_lk_b) and length(token) <> 32) then
    raise exception 'Block 0.1: Token ist nicht 32 Zeichen (192 Bit) lang';
  end if;
  n := n + 1;

  -- ---------- 1 Ohne Anmeldung (anon) ----------
  set local role anon;
  begin
    perform 1 from public.einstellungen;
    raise exception 'Block 1.1: anon kann einstellungen lesen';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    perform 1 from public.klassen;
    raise exception 'Block 1.2: anon kann klassen lesen';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    perform 1 from public.schueler;
    raise exception 'Block 1.3: anon kann schueler (mit Token) lesen';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    perform 1 from public.kompetenzen;
    raise exception 'Block 1.4: anon kann kompetenzen lesen';
  exception when insufficient_privilege then n := n + 1;
  end;
  reset role;

  -- ---------- 2 Lehrkraft A ----------
  perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into anzahl from public.einstellungen;
  if anzahl <> 1 then raise exception 'Block 2.1: A sieht % Einstellungen statt 1', anzahl; end if;
  n := n + 1;
  update public.einstellungen set guesse_je_stufe = 9 where owner = c_lk_b;
  -- echte Kompetenzen der Lehrkraft (Import) mitzählen: nur die eigene Test-Kompetenz T-1 und keine von B
  if (select count(*) from public.klassen) <> 1 or (select count(*) from public.schueler) <> 2
     or (select count(*) from public.kompetenzen where code = 'T-1') <> 1
     or exists (select 1 from public.kompetenzen where owner <> c_lk_a) then
    raise exception 'Block 2.3: A sieht Klassen, Schüler:innen oder Kompetenzen von B';
  end if;
  n := n + 1;
  begin
    insert into public.schueler (klasse_id, pseudonym) values (c_kl_b, 'Spion-99');
    raise exception 'Block 2.4: A konnte jemanden in die Klasse von B setzen';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    insert into public.kompetenzen (code, kerncurriculum, bereich, stufe, kompetenz) values ('X', 'Realschule', 'X', '6', 'X');
    raise exception 'Block 2.5: A konnte eine Kompetenz erfinden';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    update public.kompetenzen set kompetenz = 'geändert' where code = 'T-1';
    raise exception 'Block 2.6: A konnte den Text einer Kompetenz ändern';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    update public.kompetenzen set kurzname = 'Test' where code = 'T-1';
    raise exception 'Block 2.10: A konnte einen Kurznamen ändern (legt nur Claude fest)';
  exception when insufficient_privilege then n := n + 1;
  end;
  update public.kompetenzen set ausgeblendet = true where code = 'T-1';
  insert into public.klassen (name, kerncurriculum) values ('Neu 5c', 'Hauptschule');
  delete from public.klassen where id = c_kl_b;
  update public.schueler set pseudonym = 'Gekapert' where klasse_id = c_kl_b;
  update public.kompetenzen set ausgeblendet = true where owner = c_lk_b;
  reset role;
  if not (select ausgeblendet from public.kompetenzen where owner = c_lk_a and code = 'T-1') then
    raise exception 'Block 2.7: A kann eine Kompetenz nicht ausblenden';
  end if;
  n := n + 1;
  if not exists (select 1 from public.klassen where owner = c_lk_a and name = 'Neu 5c') then
    raise exception 'Block 2.8: A kann keine Klasse anlegen';
  end if;
  n := n + 1;
  if not exists (select 1 from public.klassen where id = c_kl_b)
     or exists (select 1 from public.schueler where pseudonym = 'Gekapert')
     or exists (select 1 from public.kompetenzen where owner = c_lk_b and ausgeblendet) then
    raise exception 'Block 2.9: A konnte Daten von B ändern oder löschen';
  end if;
  n := n + 1;
  if (select guesse_je_stufe from public.einstellungen where owner = c_lk_b) <> 5 then
    raise exception 'Block 2.2: A konnte Einstellungen von B ändern';
  end if;
  n := n + 1;

  -- ---------- 3 Lehrkraft B ----------
  perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    insert into public.einstellungen (owner) values (c_lk_a);
    raise exception 'Block 3.1: B konnte Einstellungen für A anlegen';
  exception when insufficient_privilege then n := n + 1;
  end;
  reset role;

  -- ---------- 4 Aufgaben (Phase 4) ----------
  insert into public.kompetenzen (owner, code, kerncurriculum, bereich, stufe, kompetenz) values
    (c_lk_a, 'T-2', 'Realschule', 'Test', '6', 'Testkompetenz A2');
  insert into public.aufgaben (owner, typ, titel, loesung) values
    (c_lk_b, 'lueckentext', 'B-Aufgabe', '{"teile":[{"t":"luecke","id":0,"loesungen":["x"]}]}');

  set local role anon;
  begin
    perform 1 from public.aufgaben;
    raise exception 'Block 4.1: anon kann aufgaben lesen';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    perform public.pruefe_aufgabe('lueckentext', '{}'::jsonb, '{}'::jsonb);
    raise exception 'Block 4.2: anon darf pruefe_aufgabe aufrufen';
  exception when insufficient_privilege then n := n + 1;
  end;
  reset role;

  perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
  set local role authenticated;
  -- je Format eine Aufgabe, so wie der Editor sie speichert (nur loesung, inhalt macht die Datenbank)
  insert into public.aufgaben (typ, titel, loesung) values
    ('lueckentext', 'T-lueckentext', '{"gross_klein_beachten":true,"text":"Ich weiß, [dass] du kommst.","teile":[
      {"t":"text","v":"Ich weiß, "},{"t":"luecke","id":0,"loesungen":["dass"],"hinweis":"Konjunktion"},{"t":"text","v":" du kommst."}]}'),
    ('auswahl', 'T-auswahl', '{"teile":[{"t":"auswahl","id":0,"optionen":["das","dass"],"richtig":[1]},
      {"t":"auswahl","id":1,"optionen":["Hund","laufen","Baum"],"richtig":[0,2]}]}'),
    ('zuordnen', 'T-zuordnen', '{"kategorien":["Subjekt","Prädikat"],"teile":[
      {"t":"einheit","id":0,"v":"Der Hund","kategorie":"Subjekt"},{"t":"text","v":" "},
      {"t":"einheit","id":1,"v":"bellt","kategorie":"Prädikat"},{"t":"einheit","id":2,"v":"laut","kategorie":null}]}'),
    ('fehler', 'T-fehler', '{"korrigieren":true,"anzahl_zeigen":true,"teile":[
      {"t":"wort","id":0,"v":"Ich","korrekturen":null},{"t":"text","v":" "},{"t":"wort","id":1,"v":"weis","korrekturen":["weiß"]},
      {"t":"text","v":" "},{"t":"wort","id":2,"v":"es.","korrekturen":null}]}'),
    ('reihenfolge', 'T-reihenfolge', '{"teile":[{"t":"reihe","id":0,"satzart":"Aussagesatz","zeichen":".","varianten":2,
      "bausteine":[{"k":"zzz","v":"gestern"},{"k":"aaa","v":"bin ich"},{"k":"mmm","v":"ins Kino"},{"k":"bbb","v":"gegangen"}],
      "loesungen":[["Gestern","bin ich","ins Kino","gegangen."],["Ins Kino","bin ich","gestern","gegangen."]]}]}'),
    ('ueberarbeiten', 'T-ueberarbeiten', '{"teile":[{"t":"versionen","id":0,"kontext":"Im Zoo.","optionen":["A","B"],
      "richtig":[1],"hinweise":["Hinweis A","Hinweis B"]}]}'),
    ('erklaerung', 'T-erklaerung', '{"teile":[],"erklaerung":{"text":"Text","merke":"Merke","beispiele":["Beispiel"]}}');
  if (select count(*) from public.aufgaben) <> 7 then
    raise exception 'Block 4.3: A sieht % Aufgaben statt der eigenen 7', (select count(*) from public.aufgaben);
  end if;
  n := n + 1;
  begin
    insert into public.aufgaben (typ, titel, loesung, inhalt) values ('lueckentext', 'Trick', '{}', '{"teile":[]}');
    raise exception 'Block 4.4: A kann inhalt selbst schreiben (muss aus loesung entstehen)';
  exception when insufficient_privilege then n := n + 1;
  end;
  begin
    insert into public.aufgabe_kompetenzen (aufgabe_id, kompetenz_id)
    select a.id, k.id from public.aufgaben a, public.kompetenzen k where a.titel = 'T-auswahl' and k.code = 'T-1';
    raise exception 'Block 4.5: A konnte eine ausgeblendete Kompetenz zuordnen';
  exception when insufficient_privilege then n := n + 1;
  end;
  insert into public.aufgabe_kompetenzen (aufgabe_id, kompetenz_id)
  select a.id, k.id from public.aufgaben a, public.kompetenzen k where a.titel = 'T-auswahl' and k.code = 'T-2';
  -- erneutes Speichern wie im Editor (alle Felder, auch typ)
  update public.aufgaben set typ = 'lueckentext', titel = 'T-lueckentext', anweisung = 'Ergänze.', farbig = true, hinweis = null,
    rueckmeldung_fehler = null, stufe = 1, loesung = loesung where titel = 'T-lueckentext';
  if (select stufe from public.aufgaben where titel = 'T-lueckentext') <> 1 then
    raise exception 'Block 4.12: A kann die eigene Aufgabe nicht erneut speichern';
  end if;
  n := n + 1;
  reset role;
  begin
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    insert into public.aufgabe_kompetenzen (aufgabe_id, kompetenz_id)
    select a.id, (select id from public.kompetenzen where owner = c_lk_b and code = 'T-1')
    from public.aufgaben a where a.titel = 'T-auswahl';
    raise exception 'Block 4.6: A konnte eine Kompetenz von B zuordnen';
  exception when insufficient_privilege or not_null_violation then n := n + 1;
  end;
  reset role;
  if (select count(*) from public.aufgabe_kompetenzen ak join public.aufgaben a on a.id = ak.aufgabe_id where a.owner = c_lk_a) <> 1 then
    raise exception 'Block 4.7: A kann eine eigene Kompetenz nicht zuordnen';
  end if;
  n := n + 1;

  -- Keine Lösung in der Schüler-Fassung (je Format ein Block)
  declare
    v_typ text;
    v_inhalt jsonb;
  begin
    for v_typ, v_inhalt in select typ, inhalt from public.aufgaben where owner = c_lk_a loop
      if v_inhalt::text ~ '"(loesungen|richtig|korrekturen|kategorie|hinweise|gross_klein_beachten)"'
         or v_inhalt ? 'text' then
        raise exception 'Block 4.8: Schüler-Fassung (%) enthält eine Lösung: %', v_typ, v_inhalt;
      end if;
      n := n + 1;
    end loop;
  end;
  if (select inhalt::text ~ 'dass' from public.aufgaben where titel = 'T-lueckentext')
     or (select inhalt::text ~ 'weiß' from public.aufgaben where titel = 'T-fehler')
     or (select (inhalt ->> 'anzahl_fehler')::int from public.aufgaben where titel = 'T-fehler') <> 1
     or (select inhalt -> 'teile' -> 0 -> 'bausteine' -> 0 ->> 'k' from public.aufgaben where titel = 'T-reihenfolge') <> 'aaa'
     or (select (inhalt -> 'teile' -> 1 ->> 'mehrfach')::boolean from public.aufgaben where titel = 'T-auswahl') is not true
     or (select inhalt -> 'teile' -> 1 ->> 'hinweis' from public.aufgaben where titel = 'T-lueckentext') is distinct from 'Konjunktion'
     or (select inhalt -> 'erklaerung' ->> 'merke' from public.aufgaben where titel = 'T-erklaerung') <> 'Merke' then
    raise exception 'Block 4.9: Schüler-Fassung ist unvollständig oder verrät etwas';
  end if;
  n := n + 1;

  -- Prüfen (wie alt): je Format richtig und nicht richtig
  declare
    function_ok boolean;
    l jsonb;
  begin
    for function_ok, l in
      select (public.pruefe_aufgabe(a.typ, a.loesung, t.antwort) ->> 'richtig')::boolean = t.soll, a.loesung
      from public.aufgaben a
      join (values
        ('T-lueckentext', '{"0":"dass"}'::jsonb, true), ('T-lueckentext', '{"0":"Dass"}', false),
        ('T-auswahl', '{"0":[1],"1":[2,0]}', true), ('T-auswahl', '{"0":[1],"1":[0]}', false),
        ('T-zuordnen', '{"0":"Subjekt","1":"Prädikat"}', true), ('T-zuordnen', '{"0":"Subjekt","1":"Prädikat","2":"Subjekt"}', false),
        ('T-fehler', '{"1":"weiß"}', true), ('T-fehler', '{"1":true}', false), ('T-fehler', '{}', false),
        ('T-reihenfolge', '{"0":[["zzz","aaa","mmm","bbb"],["mmm","aaa","zzz","bbb"]]}', true),
        ('T-reihenfolge', '{"0":[["zzz","aaa","mmm","bbb"],["zzz","aaa","mmm","bbb"]]}', false),
        ('T-ueberarbeiten', '{"0":[1]}', true), ('T-ueberarbeiten', '{"0":[0]}', false),
        ('T-erklaerung', '{}', true)
      ) t (titel, antwort, soll) on t.titel = a.titel
      where a.owner = c_lk_a
    loop
      if not function_ok then raise exception 'Block 4.10: pruefe_aufgabe bewertet falsch: %', l; end if;
    end loop;
    n := n + 1;
  end;
  if (select public.pruefe_aufgabe('fehler', loesung, '{}') -> 'luecken' -> 0 -> 'id' from public.aufgaben where titel = 'T-fehler') <> 'null'::jsonb
     or (select public.pruefe_aufgabe('ueberarbeiten', loesung, '{"0":[0]}') -> 'luecken' -> 0 -> 'hinweise'
         from public.aufgaben where titel = 'T-ueberarbeiten') <> '["Hinweis A","Hinweis B"]'::jsonb then
    raise exception 'Block 4.11: nicht gefundener Fehler wird verraten oder Hinweise fehlen nach dem Prüfen';
  end if;
  -- nur Groß/klein falsch → Hinweis gross_klein; anderer Fehler → kein Hinweis
  if (select public.pruefe_aufgabe('lueckentext', loesung, '{"0":"Dass"}') -> 'luecken' -> 0 ->> 'gross_klein' from public.aufgaben where titel = 'T-lueckentext') is distinct from 'true'
     or (select public.pruefe_aufgabe('lueckentext', loesung, '{"0":"das"}') -> 'luecken' -> 0 ? 'gross_klein' from public.aufgaben where titel = 'T-lueckentext') then
    raise exception 'Block 4.12: Hinweis auf Groß- und Kleinschreibung falsch';
  end if;
  n := n + 1;
  n := n + 1;

  -- ---------- 5 Diktat (Phase 5) ----------
  insert into public.aufgaben (owner, typ, titel, loesung) values
    (c_lk_a, 'diktat', 'D-ab', '{"modus":"abschreiben","text":"„Hallo“, sagte er. Wir gehen.","saetze":["„Hallo“, sagte er.","Wir gehen."]}'),
    (c_lk_a, 'diktat', 'D-merk', '{"modus":"merken","text":"„Hallo“, sagte er. Wir gehen.","saetze":["„Hallo“, sagte er.","Wir gehen."]}');
  if (select inhalt ? 'text' or inhalt -> 'saetze' ->> 1 <> 'Wir gehen.' or inhalt ->> 'modus' <> 'merken'
      from public.aufgaben where titel = 'D-merk') then
    raise exception 'Block 5.1: Schüler-Fassung des Diktats falsch';
  end if;
  n := n + 1;
  declare
    l_ab jsonb := (select loesung from public.aufgaben where titel = 'D-ab');
    l_merk jsonb := (select loesung from public.aufgaben where titel = 'D-merk');
    e jsonb;
  begin
    e := public.pruefe_aufgabe('diktat', l_ab, '{"fehler":[]}');
    if not ((e ->> 'fehlerfrei')::boolean and (e ->> 'richtig')::boolean) then raise exception 'Block 5.2: Abschreiben ohne Fehler: %', e; end if;
    e := public.pruefe_aufgabe('diktat', l_ab, '{"fehler":[0, 0, 999]}');
    if (e ->> 'fehlerfrei')::boolean or not (e ->> 'richtig')::boolean then raise exception 'Block 5.3: ein Fehler = geschafft, nicht fehlerfrei: %', e; end if;
    e := public.pruefe_aufgabe('diktat', l_ab, '{"fehler":[0,1,2,3,4,5,6,7,8,9]}');
    if (e ->> 'richtig')::boolean then raise exception 'Block 5.4: viele Fehler gelten als geschafft: %', e; end if;
    e := public.pruefe_aufgabe('diktat', l_merk, '{"0":"\"Hallo\",  sagte er. ","1":"Wir gehen."}');
    if not (e ->> 'fehlerfrei')::boolean then raise exception 'Block 5.5: Typografie/Leerzeichen zählen als Fehler: %', e; end if;
    e := public.pruefe_aufgabe('diktat', l_merk, '{"0":"\"Hallo\", sagte er.","1":"wir gehen."}');
    if (e -> 'luecken' -> 1 ->> 'richtig')::boolean or not (e ->> 'richtig')::boolean or (e ->> 'fehlerfrei')::boolean then
      raise exception 'Block 5.6: Merkdiktat mit einem Fehler falsch bewertet: %', e;
    end if;
    n := n + 5;
  end;

  -- ---------- 6 Pakete und Üben (Phase 6) ----------
  declare
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    t_dachs text := (select token from public.schueler where pseudonym = 'Dachs-03');
    v_paket uuid;
    v_lt uuid := (select id from public.aufgaben where titel = 'T-lueckentext');
    v_er uuid := (select id from public.aufgaben where titel = 'T-erklaerung');
    v_b_aufgabe uuid := (select id from public.aufgaben where titel = 'B-Aufgabe');
    v_start jsonb;
    v_erg jsonb;
    v_cid uuid := gen_random_uuid();
    i integer;
    v_s_ids uuid[];
  begin
    set local role anon;
    begin
      perform 1 from public.pakete;
      raise exception 'Block 6.1: anon kann pakete lesen';
    exception when insufficient_privilege then n := n + 1;
    end;
    begin
      perform 1 from public.versuche;
      raise exception 'Block 6.2: anon kann versuche lesen';
    exception when insufficient_privilege then n := n + 1;
    end;
    reset role;

    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    insert into public.pakete (titel, jahrgaenge, zweige) values ('P-Test', '{7}', '{Realschule}') returning id into v_paket;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position)
    select v_paket, id, row_number() over (order by titel) from public.aufgaben
    where titel in ('T-lueckentext', 'T-zuordnen', 'T-auswahl', 'T-erklaerung');
    insert into public.zuweisungen (paket_id, klasse_id) values (v_paket, c_kl_a);
    begin
      insert into public.zuweisungen (paket_id, klasse_id) values (v_paket, c_kl_b);
      raise exception 'Block 6.3: A konnte ein Paket der Klasse von B zuweisen';
    exception when insufficient_privilege then n := n + 1;
    end;
    begin
      insert into public.paket_aufgaben (paket_id, aufgabe_id) values (v_paket, v_b_aufgabe);
      raise exception 'Block 6.4: A konnte eine Aufgabe von B ins Paket legen';
    exception when insufficient_privilege or not_null_violation then n := n + 1;
    end;
    begin
      insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig)
      select gen_random_uuid(), s.id, v_lt, '{}', '{}', 1, true from public.schueler s where s.pseudonym = 'Fuchs-01';
      raise exception 'Block 6.5: Lehrkraft kann Versuche selbst schreiben';
    exception when insufficient_privilege then n := n + 1;
    end;
    reset role;

    set local role anon;
    begin
      perform public.schueler_start('falscher-token-falscher-token-xx');
      raise exception 'Block 6.6: falscher Token wird angenommen';
    exception when no_data_found then n := n + 1;
    end;
    -- Jazz 2026-11-17: alle sehen alle Aufgaben des Pakets, egal mit wie vielen Sternen (keine Stufen-Auswahl mehr)
    v_start := public.schueler_start(t_fuchs);
    if jsonb_array_length(v_start -> 'pakete' -> 0 -> 'aufgaben') <> 4
       or v_start::text !~ 'T-zuordnen' or v_start::text !~ 'T-auswahl' or v_start::text !~ 'T-lueckentext' then
      raise exception 'Block 6.7: Fuchs sieht die falschen Aufgaben: %', v_start;
    end if;
    if v_start::text ~ '"(loesung|loesungen|richtig|korrekturen|kategorie|gross_klein_beachten)"' then
      raise exception 'Block 6.8: schueler_start verrät eine Lösung: %', v_start;
    end if;
    if jsonb_array_length(public.schueler_start(t_dachs) -> 'pakete') <> 0 then
      raise exception 'Block 6.9: Dachs (Klasse von B) sieht das Paket von A';
    end if;
    n := n + 3;
    begin
      perform public.antwort_abgeben(t_dachs, v_paket, v_lt, '{"0":"dass"}', gen_random_uuid());
      raise exception 'Block 6.10: Dachs konnte eine nicht zugewiesene Aufgabe abgeben';
    exception when no_data_found then n := n + 1;
    end;
    -- falsch, doppelt gesendet → ein Versuch
    v_erg := public.antwort_abgeben(t_fuchs, v_paket, v_lt, '{"0":"das"}', v_cid);
    v_erg := public.antwort_abgeben(t_fuchs, v_paket, v_lt, '{"0":"das"}', v_cid);
    if (v_erg -> 'ergebnis' ->> 'richtig')::boolean or (v_erg ->> 'versuche')::int <> 1 then
      raise exception 'Block 6.11: doppelt gesendete Antwort zählt doppelt oder falsch bewertet: %', v_erg;
    end if;
    n := n + 1;
    begin
      perform public.loesung_anzeigen(t_fuchs, v_paket, v_lt);
      raise exception 'Block 6.12: Lösung schon nach einem Versuch';
    exception when raise_exception then n := n + 1;
    end;
    perform public.antwort_abgeben(t_fuchs, v_paket, v_lt, '{"0":"das"}', gen_random_uuid());
    v_erg := public.loesung_anzeigen(t_fuchs, v_paket, v_lt);
    if v_erg <> '{"luecken":[{"id":0,"loesungen":["dass"]}]}'::jsonb then
      raise exception 'Block 6.13: Lösung nach zwei Versuchen falsch: %', v_erg;
    end if;
    n := n + 1;
    v_erg := public.antwort_abgeben(t_fuchs, v_paket, v_lt, '{"0":"dass"}', gen_random_uuid());
    v_erg := public.antwort_abgeben(t_fuchs, v_paket, v_er, '{}', gen_random_uuid());
    if not (v_erg -> 'ergebnis' ->> 'richtig')::boolean then raise exception 'Block 6.14: Erklärseite nicht erledigt'; end if;
    n := n + 1;
    reset role;
    -- Nach „Lösung ansehen“ und bei Erklärseiten zählt nichts für den Lernstand (Aufgabe 17/25)
    if exists (select 1 from public.versuche v where v.aufgabe_id in (v_lt, v_er) and v.richtig and v.zaehlt_fuer_lernstand) then
      raise exception 'Block 6.15: Versuch nach Lösung oder Erklärseite zählt für den Lernstand';
    end if;
    n := n + 1;

    -- Stufen: Regel, Vorrang der Lehrkraft, Aufstieg
    -- Regel seit Übungsumbau Schritt 5: mindestens 2 Übungen, Summe der Anteile im ersten Versuch ≥ 80 %
    if not public.stufe_aufstieg(2, 1.6) or public.stufe_aufstieg(1, 1) or public.stufe_aufstieg(2, 1.5) or not public.stufe_aufstieg(5, 4) then
      raise exception 'Block 6.16: Regel für den Aufstieg falsch';
    end if;
    n := n + 1;
    -- eine (alte) feste Stufe filtert nichts mehr
    update public.schueler set stufe_manuell = 2 where pseudonym = 'Eule-02';
    v_start := public.schueler_start(t_eule);
    if v_start::text !~ 'T-zuordnen' or v_start::text !~ 'T-lueckentext' then
      raise exception 'Block 6.17: feste Stufe blendet noch Aufgaben aus: %', v_start;
    end if;
    n := n + 1;
    for i in 1..5 loop
      insert into public.aufgaben (owner, typ, titel, stufe, loesung)
      values (c_lk_a, 'lueckentext', 'S-' || i, 1, '{"teile":[{"t":"luecke","id":0,"loesungen":["x"]}]}');
      insert into public.paket_aufgaben (paket_id, aufgabe_id) select v_paket, id from public.aufgaben where titel = 'S-' || i;
    end loop;
    v_s_ids := array(select id from public.aufgaben where titel like 'S-_' order by titel);
    set local role anon;
    for i in 1..5 loop
      perform public.antwort_abgeben(t_fuchs, v_paket, v_s_ids[i], '{"0":"x"}', gen_random_uuid());
    end loop;
    v_start := public.schueler_start(t_fuchs);
    reset role;
    -- kein automatischer Aufstieg mehr; alle Aufgaben bleiben sichtbar
    if exists (select 1 from public.schueler_stufen st join public.schueler s on s.id = st.schueler_id where s.pseudonym = 'Fuchs-01')
       or v_start::text !~ 'T-zuordnen' or v_start::text !~ 'S-1' then
      raise exception 'Block 6.18: automatischer Aufstieg läuft noch oder Aufgaben fehlen: %', v_start;
    end if;
    n := n + 1;
  end;

  -- ---------- 7 Lernstand (Phase 7) ----------
  -- Eule-02 bearbeitet 8 Aufgaben (★★★, Kompetenz T-2): vor 20–17 Tagen alles falsch, vor 4–1 Tagen alles richtig.
  -- Rechenbeispiel: Startstand 0 (--); jetzt 100 · (1+0,85+0,85²+0,85³) / (Summe 0,85⁰…0,85⁷) = 65,7 (o); Trend +2 Stufen.
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    v_dachs uuid := (select id from public.schueler where pseudonym = 'Dachs-03');
    v_t2 uuid := (select id from public.kompetenzen where owner = c_lk_a and code = 'T-2');
    v_aufg uuid;
    v jsonb;
    i integer;
    k integer;
  begin
    for i in 1..8 loop
      insert into public.aufgaben (owner, typ, titel, stufe, loesung)
      values (c_lk_a, 'lueckentext', 'L-' || i, 3, '{"teile":[{"t":"luecke","id":0,"loesungen":["x"]}]}')
      returning id into v_aufg;
      insert into public.aufgabe_kompetenzen (aufgabe_id, kompetenz_id) values (v_aufg, v_t2);
      insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig, bearbeitet_am)
      values (gen_random_uuid(), v_eule, v_aufg, '{}', '{}', case when i > 4 then 1 else 0 end, i > 4,
              now() - make_interval(days => case when i > 4 then 9 - i else 25 - i end));
    end loop;
    -- zweiter Versuch am selben Tag zählt nicht
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig, bearbeitet_am)
    values (gen_random_uuid(), v_eule, v_aufg, '{}', '{}', 0, false, now() - interval '1 day' + interval '1 minute');

    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    select l.daten into v from public.lernstand_schueler(v_eule) l where l.kompetenz_id = v_t2;
    if abs((v ->> 'punkte')::numeric - 65.7) > 0.05 or (v ->> 'stufe')::int <> 2 or (v ->> 'anzahl')::int <> 8
       or (v ->> 'start_stufe')::int <> 0 or (v ->> 'trend_stufen')::int <> 2 or not (v ->> 'trend_gueltig')::boolean then
      raise exception 'Block 7.1: Rechenbeispiel stimmt nicht: %', v;
    end if;
    n := n + 1;
    select count(*) into k from public.lernstand_klasse(c_kl_a);
    if k <> 1 then raise exception 'Block 7.2: Klassen-Lernstand liefert % Zeilen statt 1', k; end if;
    n := n + 1;
    select count(*) into k from public.lernstand_klasse(c_kl_b);
    if k <> 0 then raise exception 'Block 7.3: A sieht den Lernstand der Klasse von B'; end if;
    select count(*) into k from public.lernstand_schueler(v_dachs);
    if k <> 0 then raise exception 'Block 7.3: A sieht den Lernstand einer Person von B'; end if;
    n := n + 1;
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    select count(*) into k from public.lernstand_schueler(v_eule);
    if k <> 0 then raise exception 'Block 7.4: B sieht den Lernstand von Eule (Klasse von A)'; end if;
    n := n + 1;
    reset role;

    set local role anon;
    declare f text;
    begin
      foreach f in array array[
        format('select * from public.lernstand_klasse(%L)', c_kl_a),
        format('select * from public.lernstand_schueler(%L)', v_eule),
        format('select public.auswertung(%L, %L, null::public.einstellungen)', v_eule, v_t2),
        format('select public.ergebnisse_zuruecksetzen(array[%L]::uuid[])', v_eule)
      ] loop
        begin
          execute f;
          raise exception 'Block 7.5: anon darf ausführen: %', f;
        exception when insufficient_privilege then null;
        end;
      end loop;
    end;
    n := n + 1;
    -- Schüler:innen: Kategorie ja, absolute Werte NIE
    v := public.schueler_entwicklung(t_eule);
    if v -> 'kompetenzen' -> 0 ->> 'kategorie' <> 'deutlich' or v ->> 'naechster_schritt' is null
       or (v -> 'kompetenzen' -> 0 ->> 'geloest')::int <> 4 then
      raise exception 'Block 7.6: Entwicklung von Eule falsch: %', v;
    end if;
    if v::text ~ '"(punkte|stufe|start_|vergleich_|trend_|verlauf|anzahl|prozent)"' or v::text ~ '65[.,]7' then
      raise exception 'Block 7.7: absolute Werte in schueler_entwicklung: %', v;
    end if;
    -- Lernweg sortiert nach „zuletzt geübt“ (Migration lernweg_zuletzt)
    if (v -> 'kompetenzen' -> 0 ->> 'zuletzt') is null then raise exception 'Block 7.7: zuletzt fehlt in schueler_entwicklung: %', v; end if;
    -- geübte Übungen zum Antippen: Titel und Thema, das Thema gibt es auch in der Themenliste
    if jsonb_array_length(v -> 'uebungen') = 0 or (v -> 'uebungen' -> 0 ->> 'titel') is null
       or not exists (select 1 from jsonb_array_elements(v -> 'kompetenzen') thema where thema ->> 'name' = v -> 'uebungen' -> 0 ->> 'kompetenz') then
      raise exception 'Block 7.7: Übungen im Lernweg falsch: %', v -> 'uebungen';
    end if;
    n := n + 2;
    begin
      perform public.schueler_entwicklung('falscher-token-falscher-token-xx');
      raise exception 'Block 7.8: Entwicklung mit falschem Token';
    exception when no_data_found then n := n + 1;
    end;
    reset role;

    -- Zurücksetzen: nur eigene Schüler:innen; alles auf Anfang außer Pseudonym und fester Stufe
    insert into public.loesung_angesehen (schueler_id, aufgabe_id) values (v_eule, v_aufg);
    insert into public.schueler_stufen (owner, schueler_id, bereich, stufe) values (c_lk_a, v_eule, 'Test', 3);
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if public.ergebnisse_zuruecksetzen(array[v_eule]) <> 0 then raise exception 'Block 7.9: B setzt Eule zurück'; end if;
    reset role;
    if not exists (select 1 from public.versuche where schueler_id = v_eule) then
      raise exception 'Block 7.9: Versuche von Eule nach Aufruf durch B weg';
    end if;
    n := n + 1;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if public.ergebnisse_zuruecksetzen(array[v_eule]) <> 1 then raise exception 'Block 7.10: A kann nicht zurücksetzen'; end if;
    reset role;
    if exists (select 1 from public.versuche where schueler_id = v_eule)
       or exists (select 1 from public.loesung_angesehen where schueler_id = v_eule)
       or exists (select 1 from public.schueler_stufen where schueler_id = v_eule)
       or (select stufe_manuell from public.schueler where id = v_eule) is distinct from 2::smallint
       or (select pseudonym from public.schueler where id = v_eule) <> 'Eule-02' then
      raise exception 'Block 7.10: Zurücksetzen unvollständig oder zu viel gelöscht';
    end if;
    n := n + 1;
  end;

  -- ---------- 8 Münzen (Phase 8, docs/SPEC-muenzen.md) ----------
  -- Stand nach Block 6 (Fuchs): T-lueckentext erst nach „Lösung ansehen“ richtig = 0, Erklärseite = 5, S-1..5 (★, 1. Versuch) = 5 × 10.
  declare
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    v_fuchs uuid := (select id from public.schueler where pseudonym = 'Fuchs-01');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v_paket uuid := (select id from public.pakete where titel = 'P-Test');
    v_er uuid := (select id from public.aufgaben where titel = 'T-erklaerung');
    v_s1 uuid := (select id from public.aufgaben where titel = 'S-1');
    v_d uuid := (select id from public.aufgaben where titel = 'D-ab');
    v_m uuid[];
    v_cid uuid := gen_random_uuid();
    v_v public.versuche;
    v jsonb;
    k integer;
  begin
    for k in 1..2 loop
      insert into public.aufgaben (owner, typ, titel, stufe, loesung)
      values (c_lk_a, 'lueckentext', 'M-' || k, 2, '{"teile":[{"t":"luecke","id":0,"loesungen":["x"]}]}');
      insert into public.paket_aufgaben (paket_id, aufgabe_id) select v_paket, id from public.aufgaben where titel = 'M-' || k;
    end loop;
    v_m := array(select id from public.aufgaben where titel like 'M-_' order by titel);

    set local role anon;
    if (public.schueler_muenzen(t_fuchs) ->> 'kontostand')::int <> 55 then
      raise exception 'Block 8.1: Kontostand nach Block 6: %', public.schueler_muenzen(t_fuchs);
    end if;
    n := n + 1;
    -- Erklärseite nur einmal; dieselbe Aufgabe am selben Tag nur einmal; doppelt gesendet = keine neuen Münzen
    v := public.antwort_abgeben(t_fuchs, v_paket, v_er, '{}', gen_random_uuid());
    if (v ->> 'muenzen')::int <> 0 then raise exception 'Block 8.2: Erklärseite zahlt zweimal: %', v; end if;
    v := public.antwort_abgeben(t_fuchs, v_paket, v_s1, '{"0":"x"}', gen_random_uuid());
    if (v ->> 'muenzen')::int <> 0 then raise exception 'Block 8.2: Aufgabe zahlt zweimal am Tag: %', v; end if;
    n := n + 1;
    -- ★★ im 2. Versuch: halb (8); doppelt gesendet: gleiche Antwort, Kontostand bleibt
    perform public.antwort_abgeben(t_fuchs, v_paket, v_m[1], '{"0":"y"}', gen_random_uuid());
    v := public.antwort_abgeben(t_fuchs, v_paket, v_m[1], '{"0":"x"}', v_cid);
    if (v ->> 'muenzen')::int <> 8 or (v ->> 'kontostand')::int <> 63 then
      raise exception 'Block 8.3: 2. Versuch bringt nicht die Hälfte: %', v;
    end if;
    v := public.antwort_abgeben(t_fuchs, v_paket, v_m[1], '{"0":"x"}', v_cid);
    if (v ->> 'kontostand')::int <> 63 then raise exception 'Block 8.4: doppelt gesendet zahlt doppelt: %', v; end if;
    n := n + 2;
    -- 3. Versuch des Tages: nichts
    perform public.antwort_abgeben(t_fuchs, v_paket, v_m[2], '{"0":"y"}', gen_random_uuid());
    perform public.antwort_abgeben(t_fuchs, v_paket, v_m[2], '{"0":"y"}', gen_random_uuid());
    v := public.antwort_abgeben(t_fuchs, v_paket, v_m[2], '{"0":"x"}', gen_random_uuid());
    if (v ->> 'muenzen')::int <> 0 then raise exception 'Block 8.5: 3. Versuch zahlt: %', v; end if;
    n := n + 1;
    -- anon darf keine Münzen schreiben, nicht schenken, nichts lesen, Vergabe nicht direkt aufrufen
    begin
      insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_fuchs, 'lehrkraft', 'x', 999);
      raise exception 'Block 8.6: anon schreibt Münzen';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.muenzen_schenken(array[v_fuchs], 100);
      raise exception 'Block 8.6: anon schenkt Münzen';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.muenzen_fuer_versuch(null::public.versuche);
      raise exception 'Block 8.6: anon ruft die Münzvergabe direkt auf';
    exception when insufficient_privilege then null;
    end;
    begin
      perform 1 from public.muenz_ereignisse;
      raise exception 'Block 8.6: anon liest Münzen';
    exception when insufficient_privilege then null;
    end;
    n := n + 1;
    begin
      perform public.schueler_muenzen('falscher-token-falscher-token-xx');
      raise exception 'Block 8.7: Kontostand mit falschem Token';
    exception when no_data_found then n := n + 1;
    end;
    reset role;

    -- An einem anderen Tag zahlt dieselbe Aufgabe wieder (★★ = 15)
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig, bearbeitet_am, gespeichert_am)
    values (gen_random_uuid(), v_fuchs, v_m[1], '{}', '{}', 1, true, now() - interval '2 days', now() - interval '2 days') returning * into v_v;
    if public.muenzen_fuer_versuch(v_v) <> 15 then raise exception 'Block 8.8: anderer Tag zahlt nicht'; end if;
    n := n + 1;
    -- Ein vom iPad gemeldeter früherer Tag zählt nicht als neuer Münz-Tag (sonst bis zu 14-mal Münzen)
    v := public.antwort_abgeben(t_fuchs, v_paket, v_m[1], '{"0":"x"}', gen_random_uuid(), now() - interval '3 days');
    if (v ->> 'muenzen')::int <> 0 then raise exception 'Block 8.8b: früherer Tag vom iPad zahlt nochmal: %', v; end if;
    n := n + 1;
    -- Diktat: unter 90 % nichts; erstes Geschafft 30; Verbesserung 10; gleich gut nichts; fehlerfrei 10 + 20 extra (einmal)
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig)
    values (gen_random_uuid(), v_eule, v_d, '{}', '{}', 0.85, false) returning * into v_v;
    if public.muenzen_fuer_versuch(v_v) <> 0 then raise exception 'Block 8.9: Diktat unter 90 %% zahlt'; end if;
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig)
    values (gen_random_uuid(), v_eule, v_d, '{}', '{}', 0.92, true) returning * into v_v;
    if public.muenzen_fuer_versuch(v_v) <> 30 then raise exception 'Block 8.9: erstes Geschafft zahlt nicht 30'; end if;
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig)
    values (gen_random_uuid(), v_eule, v_d, '{}', '{}', 0.92, true) returning * into v_v;
    if public.muenzen_fuer_versuch(v_v) <> 0 then raise exception 'Block 8.9: gleich gutes Diktat zahlt'; end if;
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig)
    values (gen_random_uuid(), v_eule, v_d, '{}', '{}', 1, true) returning * into v_v;
    if public.muenzen_fuer_versuch(v_v) <> 30 then raise exception 'Block 8.9: fehlerfrei zahlt nicht 10 + 20'; end if;
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig)
    values (gen_random_uuid(), v_eule, v_d, '{}', '{}', 1, true) returning * into v_v;
    if public.muenzen_fuer_versuch(v_v) <> 0 then raise exception 'Block 8.9: fehlerfrei zahlt zweimal'; end if;
    n := n + 1;

    -- Lehrkraft schenkt: nur eigenen Schüler:innen, 1–1000; liest nur eigene
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if public.muenzen_schenken(array[v_fuchs], 50) <> 0 then raise exception 'Block 8.10: B schenkt Fuchs (Klasse von A) Münzen'; end if;
    if exists (select 1 from public.muenz_ereignisse where schueler_id = v_fuchs) then
      raise exception 'Block 8.10: B liest Münzen von Fuchs';
    end if;
    reset role;
    n := n + 1;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin
      perform public.muenzen_schenken(array[v_fuchs], 0);
      raise exception 'Block 8.11: 0 Münzen geschenkt';
    exception when invalid_parameter_value then null;
    end;
    k := public.muenzen_schenken(array[v_fuchs, v_eule], 50, 'Mitarbeit');
    if k <> 2
       or (select sum(muenzen) from public.muenz_ereignisse where schueler_id = v_fuchs) <> 128 then
      raise exception 'Block 8.11: A kann nicht schenken (%)', k;
    end if;
    reset role;
    -- Eule sieht die Nachricht einmal; nach „gesehen“ ist sie weg; fremde Ids ändern nichts
    set local role anon;
    v := public.schueler_muenzen(t_eule);
    if jsonb_array_length(v -> 'geschenke') <> 1 or v -> 'geschenke' -> 0 ->> 'nachricht' <> 'Mitarbeit'
       or (v -> 'geschenke' -> 0 ->> 'muenzen')::int <> 50 then
      raise exception 'Block 8.13: Nachricht der Lehrkraft fehlt: %', v;
    end if;
    perform public.geschenke_gesehen(t_fuchs, array[(v -> 'geschenke' -> 0 ->> 'id')::uuid]);
    if jsonb_array_length(public.schueler_muenzen(t_eule) -> 'geschenke') <> 1 then
      raise exception 'Block 8.13: Fuchs kann die Nachricht von Eule als gesehen markieren';
    end if;
    perform public.geschenke_gesehen(t_eule, array[(v -> 'geschenke' -> 0 ->> 'id')::uuid]);
    if jsonb_array_length(public.schueler_muenzen(t_eule) -> 'geschenke') <> 0 then
      raise exception 'Block 8.13: Nachricht nach „gesehen“ noch da';
    end if;
    reset role;
    n := n + 1;
    -- Jazz 2026-11-17 (Antwort 8): Zurücksetzen behält die Münzen
    declare
      v_vorher integer := public.kontostand(v_fuchs);
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
      set local role authenticated;
      perform public.ergebnisse_zuruecksetzen(array[v_fuchs]);
      reset role;
      if v_vorher = 0 or public.kontostand(v_fuchs) <> v_vorher then raise exception 'Block 8.12: Münzen nach Zurücksetzen verändert'; end if;
    end;
    -- Aufräumen nur für die folgenden Tests (wie das alte Zurücksetzen)
    delete from public.pflanzungen where schueler_id = v_fuchs;
    delete from public.vorrat where schueler_id = v_fuchs;
    delete from public.belohnungen where schueler_id = v_fuchs;
    delete from public.besitz where schueler_id = v_fuchs;
    delete from public.muenz_ereignisse where schueler_id = v_fuchs;
    n := n + 2;
  end;

  -- ---------- 9 Shop (Phase 8) ----------
  -- Eule nach Block 8: Diktat 30 + 30, Geschenk 50 = 110 verdient
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    v jsonb;
  begin
    set local role anon;
    v := public.schueler_shop(t_eule);
    if (v ->> 'kontostand')::int <> 110 or v -> 'angebot' @> '[{"id":"tomate"}]' or not (v -> 'angebot' @> '[{"id":"karotte"}]')
       or v -> 'angebot' @> '[{"id":"tulpe"}]' or (v -> 'gesperrt')::text ~ '"(name|preis|id|ab_verdient)"'
       or (v -> 'gesperrt' -> 0 ->> 'fehlt')::int is distinct from 90 then -- verdient 110, nächste Stufe ab 200
      raise exception 'Block 9.1: Shop-Angebot falsch: %', v;
    end if;
    n := n + 1;
    begin
      perform public.kaufen(t_eule, 'tomate');
      raise exception 'Block 9.2: gesperrter Artikel gekauft';
    exception when raise_exception then
      if sqlerrm !~ 'noch nicht' then raise; end if;
    end;
    begin
      perform public.kaufen(t_eule, 'tulpe');
      raise exception 'Block 9.2: Belohnungs-Samen gekauft';
    exception when raise_exception then
      if sqlerrm !~ 'noch nicht' then raise; end if;
    end;
    n := n + 1;
    if (public.kaufen(t_eule, 'karotte') ->> 'kontostand')::int <> 95 then raise exception 'Block 9.3: Kauf zieht falsch ab'; end if;
    -- Feld kostet seit Modell A 80 (Jazz 2026-11-18, M2)
    if (public.kaufen(t_eule, 'feld') ->> 'kontostand')::int <> 15 then raise exception 'Block 9.3: Feld falsch abgezogen'; end if;
    begin
      perform public.kaufen(t_eule, 'feld');
      raise exception 'Block 9.4: Kauf ohne genug Münzen';
    exception when raise_exception then
      if sqlerrm !~ 'reichen' then raise; end if;
    end;
    -- Kauf ändert nichts am Freischalten (verdient bleibt 110)
    if (public.schueler_shop(t_eule) -> 'angebot') @> '[{"id":"tomate"}]' then raise exception 'Block 9.4: Freischalten falsch'; end if;
    n := n + 2;
    begin
      insert into public.besitz (schueler_id, artikel_id, preis) values (v_eule, 'kuh', 0);
      raise exception 'Block 9.5: anon schreibt Besitz';
    exception when insufficient_privilege then n := n + 1;
    end;
    reset role;
    -- Höchstens 8 gekaufte Felder
    insert into public.besitz (schueler_id, artikel_id, preis) select v_eule, 'feld', 0 from generate_series(1, 7);
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_eule, 'lehrkraft', 'test-viel', 1000);
    set local role anon;
    begin
      perform public.kaufen(t_eule, 'feld');
      raise exception 'Block 9.6: mehr als 8 Felder gekauft';
    exception when raise_exception then
      if sqlerrm !~ 'Mehr Felder' then raise; end if;
    end;
    -- mit 1110 verdient: Tomate (ab 200) jetzt im Angebot
    if not (public.schueler_shop(t_eule) -> 'angebot') @> '[{"id":"tomate"}]' then raise exception 'Block 9.6: Freischalten wirkt nicht'; end if;
    reset role;
    -- Jazz 2026-11-17: höchstens 2 Kühe (die Scheune hat 2 Plätze)
    insert into public.besitz (schueler_id, artikel_id, preis) select v_eule, 'kuh', 0 from generate_series(1, 2);
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_eule, 'lehrkraft', 'test-kuh', 500);
    set local role anon;
    begin
      perform public.kaufen(t_eule, 'kuh');
      raise exception 'Block 9.6: dritte Kuh gekauft';
    exception when raise_exception then
      if sqlerrm !~ 'nur 2 Kühe' then raise; end if;
    end;
    -- Jazz 2026-11-17 (Schritt 3a): Deko hat Platz und Farbe; jedes Stück eine neue Farbe; nur passende Plätze; Tauschen räumt in die Truhe
    declare
      b1 uuid; b2 uuid;
    begin
      b1 := (public.kaufen(t_eule, 'busch') ->> 'besitz')::uuid;
      b2 := (public.kaufen(t_eule, 'busch') ->> 'besitz')::uuid;
      reset role;
      if (select farbe from public.besitz where id = b2) <> (select farbe from public.besitz where id = b1) + 1
         or exists (select 1 from public.besitz where id in (b1, b2) and platz is not null) then
        raise exception 'Block 9.6b: Farbe oder Platz nach dem Kauf falsch';
      end if;
      set local role anon;
      begin
        perform public.deko_aufstellen(t_eule, b1, 'B1');
        raise exception 'Block 9.6b: Busch ins Beet gestellt';
      exception when raise_exception then
        if sqlerrm !~ 'passt dort nicht' then raise; end if;
      end;
      perform public.deko_aufstellen(t_eule, b1, 'D1');
      perform public.deko_aufstellen(t_eule, b2, 'D1');
      reset role;
      if (select platz from public.besitz where id = b1) is not null or (select platz from public.besitz where id = b2) <> 'D1' then
        raise exception 'Block 9.6b: Tauschen falsch';
      end if;
      set local role anon;
      if not (public.schueler_farm(t_eule) -> 'deko') @> jsonb_build_array(jsonb_build_object('id', b2, 'platz', 'D1')) then
        raise exception 'Block 9.6b: Farm-Daten ohne Platz und Farbe';
      end if;
      -- Jazz 2026-11-18: D21 (früher der rechte Napf) ist ein kleiner Platz, D22 gibt es nicht
      perform public.deko_aufstellen(t_eule, b2, 'D21');
      begin
        perform public.deko_aufstellen(t_eule, b2, 'D22');
        raise exception 'Block 9.6b: Platz D22 angenommen';
      exception when raise_exception then
        if sqlerrm !~ 'passt dort nicht' then raise; end if;
      end;
      perform public.deko_aufstellen(t_eule, b2, null);
      reset role;
      if (select platz from public.besitz where id = b2) is not null then raise exception 'Block 9.6b: in die Truhe geht nicht'; end if;
      set local role anon;
      -- Schritt 3b: was es nur einmal gibt (hoechstens = 1), kann man nicht zweimal kaufen (hier die Truhe, nur im Test begrenzt)
      reset role;
      update public.shop_artikel set hoechstens = 1 where id = 'truhe';
      set local role anon;
      perform public.kaufen(t_eule, 'truhe');
      begin
        perform public.kaufen(t_eule, 'truhe');
        raise exception 'Block 9.6b: Truhe zweimal gekauft';
      exception when raise_exception then
        if sqlerrm !~ 'nur eins' then raise; end if;
      end;
      -- Jazz 2026-11-18: Jahreszeit-Deko nur in ihren Monaten (Geschenk im Test auf den nächsten Monat gelegt, dann auf diesen)
      reset role;
      update public.shop_artikel set monate = array[extract(month from public.heute())::integer % 12 + 1] where id = 'geschenk';
      set local role anon;
      if (public.schueler_shop(t_eule) -> 'angebot') @> '[{"id":"geschenk"}]' then raise exception 'Block 9.6b: Geschenk außerhalb der Saison im Shop'; end if;
      begin
        perform public.kaufen(t_eule, 'geschenk');
        raise exception 'Block 9.6b: Geschenk außerhalb der Saison gekauft';
      exception when raise_exception then
        if sqlerrm !~ 'noch nicht' then raise; end if;
      end;
      reset role;
      update public.shop_artikel set monate = array[extract(month from public.heute())::integer] where id = 'geschenk';
      set local role anon;
      perform public.kaufen(t_eule, 'geschenk');
    end;
    n := n + 1;
    n := n + 1;
    reset role;
    n := n + 1;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.ergebnisse_zuruecksetzen(array[v_eule]);
    reset role;
    if not exists (select 1 from public.besitz where schueler_id = v_eule) then raise exception 'Block 9.7: Besitz nach Zurücksetzen weg'; end if;
    -- Aufräumen nur für die folgenden Tests (wie das alte Zurücksetzen)
    delete from public.pflanzungen where schueler_id = v_eule;
    delete from public.vorrat where schueler_id = v_eule;
    delete from public.belohnungen where schueler_id = v_eule;
    delete from public.besitz where schueler_id = v_eule;
    delete from public.muenz_ereignisse where schueler_id = v_eule;
    n := n + 1;
  end;

  -- ---------- 10 Felder (Phase 8) ----------
  -- Eule (nach Block 9 zurückgesetzt) bekommt 1000 Münzen von der Lehrkraft (gießen nicht), kauft eine Karotte (Bedarf 4)
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    v jsonb;
  begin
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_eule, 'lehrkraft', 'test-farm', 1000);
    set local role anon;
    perform public.kaufen(t_eule, 'karotte');
    v := public.pflanzen(t_eule, 0, 'karotte');
    if v -> 'pflanzen' -> 0 ->> 'bild' <> '0' or (v -> 'pflanzen' -> 0 ->> 'reif')::boolean or jsonb_array_length(v -> 'samen') <> 0
       or (v ->> 'felder')::int <> 4 or v::text ~ '"(schritte|bedarf|wachstum)"' then
      raise exception 'Block 10.1: Pflanzen falsch: %', v;
    end if;
    n := n + 1;
    begin
      perform public.kaufen(t_eule, 'karotte');
      perform public.pflanzen(t_eule, 0, 'karotte');
      raise exception 'Block 10.2: belegtes Feld bepflanzt';
    exception when raise_exception then if sqlerrm !~ 'schon' then raise; end if;
    end;
    begin
      perform public.pflanzen(t_eule, 4, 'karotte');
      raise exception 'Block 10.2: Feld 5 ohne Kauf bepflanzt';
    exception when raise_exception then if sqlerrm !~ 'gibt es nicht' then raise; end if;
    end;
    begin
      perform public.pflanzen(t_eule, 1, 'salat');
      raise exception 'Block 10.2: ohne Samen gepflanzt';
    exception when raise_exception then if sqlerrm !~ 'hast du nicht' then raise; end if;
    end;
    begin
      perform public.ernten(t_eule, 0);
      raise exception 'Block 10.3: unreif geerntet';
    exception when raise_exception then if sqlerrm !~ 'noch nichts' then raise; end if;
    end;
    begin
      perform 1 from public.pflanzungen;
      raise exception 'Block 10.4: anon liest Pflanzungen';
    exception when insufficient_privilege then null;
    end;
    reset role;
    n := n + 3;
    -- Nur Zeit: 10 Tage bringen höchstens die Hälfte (2 von 4) → Bild 1, nicht reif
    update public.pflanzungen set gepflanzt_am = now() - interval '10 days' where schueler_id = v_eule and feld = 0;
    v := public.schueler_farm(t_eule);
    if v -> 'pflanzen' -> 0 ->> 'bild' <> '1' or (v -> 'pflanzen' -> 0 ->> 'reif')::boolean then
      raise exception 'Block 10.5: Zeit allein lässt zu viel wachsen: %', v;
    end if;
    -- Lehrkraft-Münzen gießen nicht; zwei geübte Aufgaben schon → reif
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_eule, 'lehrkraft', 'test-farm-2', 10);
    if public.schueler_farm(t_eule) -> 'pflanzen' -> 0 ->> 'bild' <> '1' then raise exception 'Block 10.5: Lehrkraft-Münzen gießen'; end if;
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen)
    values (v_eule, 'aufgabe', 'test-a1', 10), (v_eule, 'aufgabe', 'test-a2', 10);
    v := public.schueler_farm(t_eule);
    if v -> 'pflanzen' -> 0 ->> 'bild' <> '3' or not (v -> 'pflanzen' -> 0 ->> 'reif')::boolean then
      raise exception 'Block 10.6: Üben lässt nicht wachsen: %', v;
    end if;
    n := n + 2;
    set local role anon;
    v := public.ernten(t_eule, 0);
    -- Ernte liegt erst auf dem Feld, kommt mit Einsammeln in den Vorrat
    if v -> 'vorrat' <> '[]'::jsonb or v -> 'liegen' -> 0 ->> 'bei' <> 'feld:0' then raise exception 'Block 10.7: Ernte liegt nicht: %', v; end if;
    v := public.einsammeln(t_eule, (v -> 'liegen' -> 0 ->> 'id')::uuid);
    reset role;
    if jsonb_array_length(v -> 'pflanzen') <> 0 or v -> 'liegen' <> '[]'::jsonb
       or v -> 'vorrat' <> '[{"sorte":"karotte","anzahl":1}]'::jsonb or exists (select 1 from public.pflanzungen where schueler_id = v_eule and feld = 0) then
      raise exception 'Block 10.7: Ernte falsch: %', v;
    end if;
    n := n + 1;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.ergebnisse_zuruecksetzen(array[v_eule]);
    reset role;
    if not exists (select 1 from public.vorrat where schueler_id = v_eule) then
      raise exception 'Block 10.8: Vorrat nach Zurücksetzen weg';
    end if;
    -- Aufräumen nur für die folgenden Tests (wie das alte Zurücksetzen)
    delete from public.pflanzungen where schueler_id = v_eule;
    delete from public.vorrat where schueler_id = v_eule;
    delete from public.belohnungen where schueler_id = v_eule;
    delete from public.besitz where schueler_id = v_eule;
    delete from public.muenz_ereignisse where schueler_id = v_eule;
    n := n + 1;
  end;

  -- ---------- 11 Tiere füttern und verkaufen (Phase 8) ----------
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    v_huhn uuid;
    v jsonb;
    k integer;
  begin
    insert into public.besitz (schueler_id, artikel_id, preis) values (v_eule, 'huhn', 0) returning id into v_huhn;
    insert into public.vorrat (schueler_id, sorte) values (v_eule, 'karotte'), (v_eule, 'karotte');
    set local role anon;
    v := public.fuettern(t_eule, v_huhn, 'karotte');
    if not (v -> 'tiere' -> 0 ->> 'satt')::boolean or v -> 'vorrat' <> '[{"sorte":"karotte","anzahl":1}]'::jsonb
       or v -> 'liegen' -> 0 ->> 'bei' <> 'tier:' || v_huhn or v -> 'liegen' -> 0 ->> 'sorte' <> 'ei' then
      raise exception 'Block 11.1: Füttern falsch: %', v;
    end if;
    -- Liegendes kann man nicht verkaufen, erst einsammeln
    begin
      perform public.verkaufen(t_eule, 'ei');
      raise exception 'Block 11.8: liegendes Ei verkauft';
    exception when raise_exception then if sqlerrm !~ 'nicht zum Verkaufen' then raise; end if;
    end;
    -- fremde Schüler:innen können es nicht einsammeln
    declare
      t_fuchs1 text;
      v_id uuid := (v -> 'liegen' -> 0 ->> 'id')::uuid;
    begin
      reset role;
      t_fuchs1 := (select token from public.schueler where pseudonym = 'Fuchs-01');
      set local role anon;
      begin
        perform public.einsammeln(t_fuchs1, v_id);
        raise exception 'Block 11.9: fremdes Ei eingesammelt';
      exception when raise_exception then if sqlerrm !~ 'liegt hier nicht' then raise; end if;
      end;
      v := public.einsammeln(t_eule, v_id);
      begin
        perform public.einsammeln(t_eule, v_id);
        raise exception 'Block 11.9: doppelt eingesammelt';
      exception when raise_exception then if sqlerrm !~ 'liegt hier nicht' then raise; end if;
      end;
    end;
    n := n + 3;
    begin
      perform public.fuettern(t_eule, v_huhn, 'karotte');
      raise exception 'Block 11.2: zweimal am Tag gefüttert';
    exception when raise_exception then if sqlerrm !~ 'satt' then raise; end if;
    end;
    -- Verkaufsliste: Ernte und Ei mit Preis
    v := public.schueler_verkauf(t_eule);
    if not (v -> 'vorrat' @> '[{"sorte":"karotte","anzahl":1,"preis":20},{"sorte":"ei","anzahl":1,"preis":25}]') then
      raise exception 'Block 11.3: Verkaufsliste falsch: %', v;
    end if;
    n := n + 2;
    v := public.verkaufen(t_eule, 'karotte');
    v := public.verkaufen(t_eule, 'ei');
    if (v ->> 'kontostand')::int <> 45 or jsonb_array_length(v -> 'vorrat') <> 0 then raise exception 'Block 11.4: Verkauf falsch: %', v; end if;
    begin
      perform public.verkaufen(t_eule, 'ei');
      raise exception 'Block 11.4: Ei doppelt verkauft';
    exception when raise_exception then if sqlerrm !~ 'nicht zum Verkaufen' then raise; end if;
    end;
    n := n + 1;
    reset role;
    -- Besseres Futter gibt besseres Ei (Aubergine → blaues Ei)
    declare v_huhn2 uuid;
    begin
      insert into public.besitz (schueler_id, artikel_id, preis) values (v_eule, 'huhn', 0) returning id into v_huhn2;
      insert into public.vorrat (schueler_id, sorte) values (v_eule, 'aubergine');
      set local role anon;
      v := public.fuettern(t_eule, v_huhn2, 'aubergine');
      v := public.einsammeln(t_eule, (v -> 'liegen' -> 0 ->> 'id')::uuid);
      if not (v -> 'vorrat' @> '[{"sorte":"ei_blau","anzahl":1}]') then raise exception 'Block 11.7: Güte falsch: %', v; end if;
      v := public.verkaufen(t_eule, 'ei_blau');
      if (v ->> 'kontostand')::int <> 95 then raise exception 'Block 11.7: blaues Ei falsch bezahlt (50): %', v; end if;
      reset role;
      -- Modell A (M1): Verkäufe zählen nicht fürs Freischalten
      if public.verdient(v_eule) <> (select sum(muenzen) from public.muenz_ereignisse where schueler_id = v_eule and grund <> 'verkauf')
         or not exists (select 1 from public.muenz_ereignisse where schueler_id = v_eule and grund = 'verkauf') then
        raise exception 'Block 11.7b: Verkauf zählt fürs Freischalten';
      end if; n := n + 1;
    end;
    n := n + 1;
    -- Verkaufs-Münzen gießen nicht
    insert into public.pflanzungen (schueler_id, feld, sorte, gepflanzt_am) values (v_eule, 0, 'karotte', now() - interval '1 minute');
    select public.wachstum(p) into k from public.pflanzungen p where schueler_id = v_eule and feld = 0;
    if k <> 0 then raise exception 'Block 11.5: Verkauf gießt (%)', k; end if;
    n := n + 1;
    -- fremdes Tier füttern geht nicht
    insert into public.vorrat (schueler_id, sorte) values ((select id from public.schueler where pseudonym = 'Fuchs-01'), 'karotte');
    declare t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    begin
      set local role anon;
      begin
        perform public.fuettern(t_fuchs, v_huhn, 'karotte');
        raise exception 'Block 11.6: fremdes Tier gefüttert';
      exception when raise_exception then if sqlerrm !~ 'gibt es nicht' then raise; end if;
      end;
      reset role;
    end;
    n := n + 1;
  end;

  -- ---------- 12 Kein Monster-Kampf mehr (Lehrkraft 2026-11-12) ----------
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
  begin
    if exists (select 1 from pg_proc where proname = 'kampf' and pronamespace = 'public'::regnamespace) then
      raise exception 'Block 12.1: Funktion kampf gibt es noch';
    end if;
    set local role anon;
    if exists (select 1 from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ? 'kampf') then
      raise exception 'Block 12.2: Startseite liefert noch kampf';
    end if;
    reset role;
    n := n + 2;
  end;

  -- ---------- 13 Sammelalbum (Aufgabe 41c) ----------
  -- Eule hat seit Block 11 ein Huhn und Karotten geerntet, aber keine Kuh.
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    t_dachs text := (select token from public.schueler where pseudonym = 'Dachs-03');
    v jsonb;
  begin
    set local role anon;
    v := public.schueler_album(t_eule);
    if not (v @> '[{"id":"huhn","art":"tier","gesammelt":true,"name":"Huhn"},{"id":"karotte","gesammelt":true},{"id":"kuh","gesammelt":false,"name":null}]') then
      raise exception 'Block 13.1: Album falsch: %', v;
    end if;
    if exists (select 1 from jsonb_array_elements(v) x where x ->> 'art' not in ('samen', 'baum', 'tier', 'deko')) then
      raise exception 'Block 13.2: Album zeigt Felder oder Eier/Milch: %', v;
    end if;
    if not (public.schueler_album(t_dachs) @> '[{"id":"huhn","gesammelt":false}]') then
      raise exception 'Block 13.3: Dachs sieht Eules Sammlung';
    end if;
    begin
      perform public.schueler_album('falscher-token-falscher-token-xx');
      raise exception 'Block 13.4: falscher Token wird angenommen';
    exception when sqlstate 'P0002' then null;
    end;
    reset role;
    n := n + 4;
    -- Shop „Du hast …“: gepflanzte (verbrauchte) Samen zählen nicht. Dachs: zwei Karotten-Samen, einer schon gepflanzt.
    insert into public.besitz (schueler_id, artikel_id, preis, verbraucht_am)
      select id, 'karotte', 0, x from public.schueler, unnest(array[now(), null]::timestamptz[]) x where pseudonym = 'Dachs-03';
    set local role anon;
    v := public.schueler_shop(t_dachs);
    reset role;
    if (select (x ->> 'besitz')::int from jsonb_array_elements(v -> 'angebot') x where x ->> 'id' = 'karotte') is distinct from 1 then
      raise exception 'Block 13.5: Shop zählt verbrauchte Samen: %', v -> 'angebot';
    end if;
    n := n + 1;
  end;

  -- ---------- 14 Obstbäume und Boot ----------
  declare
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    t_dachs text := (select token from public.schueler where pseudonym = 'Dachs-03');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    v_baum uuid;
    v jsonb;
    k integer;
  begin
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_eule, 'lehrkraft', 'test-baum-1', 1000), (v_eule, 'lehrkraft', 'test-baum-2', 1000), (v_eule, 'lehrkraft', 'test-baum-3', 1000);
    set local role anon;
    perform public.kaufen(t_eule, 'orangenbaum');
    begin
      perform public.kaufen(t_eule, 'orangenbaum');
      raise exception 'Block 14.1: Baum doppelt gekauft';
    exception when raise_exception then if sqlerrm !~ 'schon' then raise; end if;
    end;
    perform public.kaufen(t_eule, 'boot');
    begin
      perform public.kaufen(t_eule, 'boot');
      raise exception 'Block 14.1: Boot doppelt gekauft';
    exception when raise_exception then if sqlerrm !~ 'schon' then raise; end if;
    end;
    v := public.schueler_farm(t_eule);
    v_baum := (v -> 'baeume' -> 0 ->> 'id')::uuid;
    if v -> 'baeume' -> 0 ->> 'art' <> 'orangenbaum' or (v -> 'baeume' -> 0 ->> 'tage')::int <> 0
       or not (v -> 'dinge' @> '[{"artikel":"boot","anzahl":1}]') then
      raise exception 'Block 14.2: Farm ohne Baum oder Boot: %', v;
    end if;
    n := n + 2;
    -- Ernten: drei Orangen gleich im Vorrat (nichts liegt auf der Karte), dann 14 Tage Pause (Modell A)
    v := public.baum_ernten(t_eule, v_baum);
    if not (v -> 'vorrat' @> '[{"sorte":"orange","anzahl":3}]') or v::text ~ '"bei": "baum:'
       or (v -> 'baeume' -> 0 ->> 'tage')::int <> 14 then
      raise exception 'Block 14.3: Ernte falsch: %', v;
    end if;
    begin
      perform public.baum_ernten(t_eule, v_baum);
      raise exception 'Block 14.4: zweimal in der Woche geerntet';
    exception when raise_exception then if sqlerrm !~ 'noch keine' then raise; end if;
    end;
    begin
      perform public.baum_ernten(t_dachs, v_baum);
      raise exception 'Block 14.5: fremden Baum geerntet';
    exception when raise_exception then if sqlerrm !~ 'gibt es nicht' then raise; end if;
    end;
    -- Verkaufen (Orange 15 seit Modell A)
    if not (public.schueler_verkauf(t_eule) -> 'vorrat' @> '[{"sorte":"orange","anzahl":3,"preis":15}]') then
      raise exception 'Block 14.6: Orange nicht verkaufbar: %', public.schueler_verkauf(t_eule);
    end if;
    if not (public.schueler_album(t_eule) @> '[{"id":"orangenbaum","gesammelt":true},{"id":"boot","gesammelt":true}]') then
      raise exception 'Block 14.7: Baum oder Boot fehlt im Album';
    end if;
    reset role;
    n := n + 5;
    -- Modell A (M6): nach 13 Tagen noch 1 Tag, nach 14 Tagen wieder reif
    update public.besitz set geerntet_am = now() - interval '13 days' where id = v_baum;
    select public.baum_tage(b) into k from public.besitz b where id = v_baum;
    if k <> 1 then raise exception 'Block 14.8: nach 13 Tagen % statt 1', k; end if;
    update public.besitz set geerntet_am = now() - interval '14 days' where id = v_baum;
    select public.baum_tage(b) into k from public.besitz b where id = v_baum;
    if k <> 0 then raise exception 'Block 14.8: nach 14 Tagen nicht reif (%)', k; end if;
    -- Modell A (M2, M5): Dauerhaftes doppelt, Samen wie bisher
    if (select preis from public.shop_artikel where id = 'huhn') <> 440 or (select preis from public.shop_artikel where id = 'karotte') <> 15
       or (select verkauf from public.shop_artikel where id = 'aubergine') <> 45 then
      raise exception 'Block 14.9: Preise nach Modell A falsch';
    end if; n := n + 1;
    n := n + 1;
  end;

  -- ---------- 15 Belohnung für Lernfortschritt ----------
  -- Igel-11 (Lernstand-Demo, echte Testdaten) hat Kompetenzen mit „besser“ und „deutlich“.
  declare
    t_igel text := (select token from public.schueler where pseudonym = 'Igel-11');
    v_igel uuid := (select id from public.schueler where pseudonym = 'Igel-11');
    v_besser int;
    v_deutlich int;
    v jsonb;
    v_samen_vorher int;
    v_ad uuid;
    v_ab uuid;
  begin
    -- Igel-11 und passende ★★★-Aufgaben gibt es in der echten Datenbank nicht mehr (aufgeräumt): dann selbst anlegen (wird verworfen)
    if v_igel is null then
      insert into public.schueler (owner, klasse_id, pseudonym) values (c_lk_a, c_kl_a, 'Igel-11') returning id, token into v_igel, t_igel;
      insert into public.kompetenzen (owner, code, kerncurriculum, bereich, stufe, kompetenz) values
        (c_lk_a, 'T-15a', 'Realschule', 'Test', '6', 'Testkompetenz 15a'), (c_lk_a, 'T-15b', 'Realschule', 'Test', '6', 'Testkompetenz 15b');
      with neu as (
        insert into public.aufgaben (owner, typ, titel, stufe, loesung)
        select c_lk_a, 'lueckentext', 'L15-' || c, 3, '{"teile":[{"t":"luecke","id":0,"loesungen":["x"]}]}'
        from unnest(array['T-15a', 'T-15b']) c
        returning id, titel
      )
      insert into public.aufgabe_kompetenzen (aufgabe_id, kompetenz_id)
      select neu.id, k.id from neu join public.kompetenzen k on k.owner = c_lk_a and k.code = substr(neu.titel, 5);
    end if;
    -- Eigene Lernstand-Daten (echte Versuche von Igel-11 gibt es nicht mehr; alles wird am Ende verworfen):
    -- je eine ★★★-Aufgabe mit genau einer Kompetenz aus dem KC der Klasse, zwei verschiedene Kompetenzen.
    -- Aufgabe D: 4 Tage 0 %, dann 6 Tage 100 % → von „--“ auf „+“ (deutlich). Aufgabe B: 6 Tage 60 %, dann 6 Tage 80 % (eine Stufe, besser).
    delete from public.versuche where schueler_id = v_igel;
    with kandidaten as (
      select a.id as aufgabe, min(ak.kompetenz_id::text) as kompetenz
      from public.aufgaben a
      join public.aufgabe_kompetenzen ak on ak.aufgabe_id = a.id
      join public.kompetenzen k on k.id = ak.kompetenz_id
        and k.kerncurriculum = (select kl.kerncurriculum from public.klassen kl join public.schueler s on s.klasse_id = kl.id where s.id = v_igel)
        and k.owner = (select s.owner from public.schueler s where s.id = v_igel)
      where a.stufe = 3 and a.typ <> 'erklaerung'
      group by a.id having count(*) = 1
    ), d as (select * from kandidaten order by kompetenz, aufgabe limit 1)
    select d.aufgabe, (select k2.aufgabe from kandidaten k2 where k2.kompetenz <> d.kompetenz order by k2.kompetenz, k2.aufgabe limit 1)
    into v_ad, v_ab from d;
    -- selbst angelegte Aufgaben (s. o.) haben Vorrang
    if exists (select 1 from public.aufgaben where owner = c_lk_a and titel = 'L15-T-15a') then
      v_ad := (select id from public.aufgaben where owner = c_lk_a and titel = 'L15-T-15a');
      v_ab := (select id from public.aufgaben where owner = c_lk_a and titel = 'L15-T-15b');
    end if;
    insert into public.versuche (client_id, schueler_id, aufgabe_id, antworten, ergebnis, anteil_richtig, richtig, zaehlt_fuer_lernstand, bearbeitet_am)
    select gen_random_uuid(), v_igel, x.aufgabe, '{}', '{}', x.anteil, x.anteil = 1, true, now() - make_interval(days => x.tag)
    from (
      select v_ad as aufgabe, 0::numeric as anteil, t as tag from generate_series(17, 20) t
      union all select v_ad, 1, t from generate_series(5, 10) t
      union all select v_ab, 0.6, t from generate_series(17, 22) t
      union all select v_ab, 0.8, t from generate_series(5, 10) t
    ) x;
    delete from public.belohnungen where schueler_id = v_igel;
    select count(*) filter (where x ->> 'kategorie' in ('besser', 'deutlich')), count(*) filter (where x ->> 'kategorie' = 'deutlich')
      into v_besser, v_deutlich
    from jsonb_array_elements(public.schueler_entwicklung(t_igel) -> 'kompetenzen') x;
    if v_deutlich = 0 or v_besser <= v_deutlich then raise exception 'Block 15.0: Testdaten Igel-11 passen nicht (% / %): %', v_besser, v_deutlich, public.schueler_entwicklung(t_igel) -> 'kompetenzen'; end if;
    select count(*) into v_samen_vorher from public.besitz where schueler_id = v_igel and artikel_id in ('tulpe', 'rose');
    set local role anon;
    begin
      perform 1 from public.belohnungen;
      raise exception 'Block 15.1: anon liest belohnungen';
    exception when insufficient_privilege then null;
    end;
    v := public.belohnungen_holen(t_igel);
    if jsonb_array_length(v) <> v_besser + v_deutlich then raise exception 'Block 15.2: % statt % Belohnungen', jsonb_array_length(v), v_besser + v_deutlich; end if;
    if v::text ~ 'punkte|trend' then raise exception 'Block 15.2: Belohnung verrät Punkte'; end if;
    -- abwechselnd: erster Samen Tulpe, zweiter Rose; erste Deko rosa, zweite (falls es sie gibt) blau
    if (select array_agg(x ->> 'artikel' order by o) from jsonb_array_elements(v) with ordinality y(x, o) where x ->> 'stufe' = 'besser')[1:2]
       <> array['tulpe', 'rose'] then raise exception 'Block 15.3: Samen nicht abwechselnd: %', v; end if;
    if (select array_agg(x ->> 'artikel' order by o) from jsonb_array_elements(v) with ordinality y(x, o) where x ->> 'stufe' = 'deutlich')[1]
       <> 'katze_rosa' then raise exception 'Block 15.3: erste Deko nicht rosa: %', v; end if;
    -- zweimal holen gibt nichts doppelt
    perform public.belohnungen_holen(t_igel);
    reset role;
    if (select count(*) from public.besitz where schueler_id = v_igel and artikel_id in ('tulpe', 'rose')) <> v_samen_vorher + v_besser then
      raise exception 'Block 15.4: Samen doppelt oder fehlen';
    end if;
    set local role anon;
    perform public.belohnungen_gesehen(t_igel, array(select (x ->> 'id')::uuid from jsonb_array_elements(v) x));
    if public.belohnungen_holen(t_igel) <> '[]'::jsonb then raise exception 'Block 15.5: gesehene Belohnung kommt wieder'; end if;
    reset role;
    -- 15.6 Wachsende Deko (Jazz 2026-11-17): Kinder lesen die Tabellen nicht; Schritte = neu je Kompetenz mit Lernstand + besser + deutlich
    delete from public.wachstum_ereignisse where schueler_id = v_igel;
    delete from public.wachstum_stufen where schueler_id = v_igel;
    set local role anon;
    begin
      perform 1 from public.wachstum_ereignisse;
      raise exception 'Block 15.6: anon liest wachstum_ereignisse';
    exception when insufficient_privilege then null;
    end;
    begin
      perform 1 from public.wachstum_stufen;
      raise exception 'Block 15.6: anon liest wachstum_stufen';
    exception when insufficient_privilege then null;
    end;
    v := public.wachstum_holen(t_igel);
    reset role;
    if jsonb_array_length(v) <> 8 or v::text ~ 'kompetenz|punkte|trend|schritte' then raise exception 'Block 15.7: falsche Antwort: %', v; end if;
    -- Igel-11 hat genau 2 Kompetenzen mit Lernstand (s. o.)
    if (select sum((x ->> 'stufe')::int - 1) from jsonb_array_elements(v) x) <> 2 + v_besser + v_deutlich then
      raise exception 'Block 15.7: % Schritte statt %: %', (select sum((x ->> 'stufe')::int - 1) from jsonb_array_elements(v) x), 2 + v_besser + v_deutlich, v;
    end if;
    if not exists (select 1 from jsonb_array_elements(v) x where (x ->> 'neu')::boolean) then raise exception 'Block 15.7: nichts als neu markiert'; end if;
    -- 15.8 gleichmäßig: erster Schritt an W1; nach 26 Schritten alles ausgewachsen, mehr ändert nichts
    if (select array_agg(w_stufe order by w_deko) from public.wachstum_verteilen(1)) <> array[2, 1, 1, 1, 1, 1, 1, 1]
       or (select array_agg(w_stufe order by w_deko) from public.wachstum_verteilen(26)) <> array[5, 4, 4, 4, 3, 5, 5, 4]
       or (select array_agg(w_stufe order by w_deko) from public.wachstum_verteilen(99)) <> array[5, 4, 4, 4, 3, 5, 5, 4] then
      raise exception 'Block 15.8: Verteilung falsch';
    end if;
    -- 15.9 gesehen: nichts mehr neu; Ergebnisse weg → nichts schrumpft
    set local role anon;
    perform public.wachstum_gesehen(t_igel);
    reset role;
    delete from public.versuche where schueler_id = v_igel;
    set local role anon;
    if public.wachstum_holen(t_igel) <> (select jsonb_agg(x || '{"neu": false}') from jsonb_array_elements(v) x) then
      raise exception 'Block 15.9: Stufen geändert oder wieder neu: %', public.wachstum_holen(t_igel);
    end if;
    reset role;
    -- 15.10 Sammelalbum: ausgewachsene Deko hat einen Sticker, wachsende noch nicht
    update public.wachstum_stufen set stufe = 5 where schueler_id = v_igel and deko = 'W1';
    update public.wachstum_stufen set stufe = 1 where schueler_id = v_igel and deko in ('W3', 'W8');
    set local role anon;
    if not (public.schueler_album(t_igel) @> '[{"id":"wachs_kirschbaum","gesammelt":true,"name":"Kirschbaum"},{"id":"wachs_sonnenblume","gesammelt":false,"name":null}]') then
      raise exception 'Block 15.10: Album zeigt ausgewachsene Deko falsch';
    end if;
    reset role;
    n := n + 5;
    n := n + 5;
  end;

  -- ---------- 16 Archiv (Übungsumbau Schritt 4): Archiviertes erscheint nirgends, Erklärseiten bleiben ----------
  declare
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    t_dachs text := (select token from public.schueler where pseudonym = 'Dachs-03');
    v_fuchs uuid := (select id from public.schueler where pseudonym = 'Fuchs-01');
    v_paket uuid := (select id from public.pakete where titel = 'P-Test' and owner = c_lk_a);
    v_lt uuid := (select id from public.aufgaben where titel = 'T-lueckentext' and owner = c_lk_a);
    v_er uuid := (select id from public.aufgaben where titel = 'T-erklaerung' and owner = c_lk_a);
    v jsonb;
    v_vorher bigint := (select count(*) from public.versuche where schueler_id = (select id from public.schueler where pseudonym = 'Fuchs-01'));
  begin
    if v_paket is null or v_lt is null or v_er is null then raise exception 'Block 16.0: Testdaten aus Block 6 fehlen'; end if;
    set local role anon;
    if not public.schueler_start(t_fuchs)::text like '%' || v_lt || '%' then raise exception 'Block 16.0: Aufgabe vor dem Archivieren unsichtbar'; end if;
    reset role;

    -- 16.1 archivierte Aufgabe: weg aus der Startseite, Abgeben und Lösung gesperrt
    update public.aufgaben set archiviert = true where id = v_lt;
    set local role anon;
    if public.schueler_start(t_fuchs)::text like '%' || v_lt || '%' then raise exception 'Block 16.1: archivierte Aufgabe sichtbar'; end if;
    begin
      perform public.antwort_abgeben(t_fuchs, v_paket, v_lt, '{"0":"das"}', gen_random_uuid());
      raise exception 'Block 16.1: archivierte Aufgabe kann abgegeben werden';
    exception when sqlstate 'P0002' then null;
    end;
    begin
      perform public.loesung_anzeigen(t_fuchs, v_paket, v_lt);
      raise exception 'Block 16.1: Lösung einer archivierten Aufgabe abrufbar';
    exception when sqlstate 'P0002' then null;
    end;
    reset role;
    n := n + 1;

    -- 16.2 archiviertes Paket: Zuweisung bleibt, aber nichts mehr sichtbar
    update public.pakete set archiviert = true where id = v_paket;
    set local role anon;
    if public.schueler_start(t_fuchs)::text like '%' || v_paket || '%' then raise exception 'Block 16.2: archiviertes Paket sichtbar'; end if;
    reset role;
    if not exists (select 1 from public.zuweisungen where paket_id = v_paket) then raise exception 'Block 16.2: Zuweisung verschwunden'; end if;
    n := n + 1;

    -- 16.3 Jazz 2026-11-17 (Antwort 9): Erklärseiten nur aus zugewiesenen Paketen. Ihr Paket ist archiviert (16.2): nicht in der Liste, nicht abgebbar
    set local role anon;
    if public.erklaerungen_liste(t_fuchs)::text like '%' || v_er || '%' then raise exception 'Block 16.3: Erklärseite aus archiviertem Paket sichtbar'; end if;
    begin
      perform public.antwort_abgeben(t_fuchs, null, v_er, '{}', gen_random_uuid());
      raise exception 'Block 16.3: Erklärseite aus archiviertem Paket abgebbar';
    exception when sqlstate 'P0002' then null;
    end;
    reset role;
    -- Paket wieder aktiv (zugewiesen): sichtbar, ohne Lösung, lesbar
    update public.pakete set archiviert = false where id = v_paket;
    set local role anon;
    v := public.erklaerungen_liste(t_fuchs);
    if not v::text like '%' || v_er || '%' then raise exception 'Block 16.3: Erklärseite aus zugewiesenem Paket fehlt: %', v; end if;
    if v::text like '%loesung"%' or v::text like '%"loesung":%' then raise exception 'Block 16.3: Liste enthält Lösungen'; end if;
    if (select x -> 'jahrgaenge' from jsonb_array_elements(v) x where x ->> 'id' = v_er::text) <> '[7]'::jsonb then
      raise exception 'Block 16.3: Doppeljahrgang fehlt: %', v;
    end if;
    v := public.antwort_abgeben(t_fuchs, null, v_er, '{}', gen_random_uuid());
    if not (v -> 'ergebnis' ->> 'richtig')::boolean then raise exception 'Block 16.3: Erklärseite nicht lesbar: %', v; end if;
    reset role;
    -- Ohne Zuweisung verschwindet sie wieder
    delete from public.zuweisungen where paket_id = v_paket;
    set local role anon;
    if public.erklaerungen_liste(t_fuchs)::text like '%' || v_er || '%' then raise exception 'Block 16.3: Erklärseite ohne Zuweisung sichtbar'; end if;
    reset role;
    n := n + 2;

    -- 16.4 Erklärseiten anderer Lehrkräfte: weder in der Liste noch abgebbar
    set local role anon;
    if public.erklaerungen_liste(t_dachs)::text like '%' || v_er || '%' then raise exception 'Block 16.4: B-Schüler sieht Erklärseite von A'; end if;
    begin
      perform public.antwort_abgeben(t_dachs, null, v_er, '{}', gen_random_uuid());
      raise exception 'Block 16.4: B-Schüler kann Erklärseite von A abgeben';
    exception when sqlstate 'P0002' then null;
    end;
    reset role;
    n := n + 1;

    -- 16.5 archivierte Erklärseite verschwindet ebenfalls; alte Versuche bleiben erhalten
    update public.aufgaben set archiviert = true where id = v_er;
    set local role anon;
    if public.erklaerungen_liste(t_fuchs)::text like '%' || v_er || '%' then raise exception 'Block 16.5: archivierte Erklärseite in der Liste'; end if;
    reset role;
    if (select count(*) from public.versuche where schueler_id = v_fuchs) <> v_vorher + 1 then
      raise exception 'Block 16.5: Versuche verändert (% statt %)', (select count(*) from public.versuche where schueler_id = v_fuchs), v_vorher + 1;
    end if;
    n := n + 1;
  end;

  -- ---------- 17 Übungen mit Runden und Durchgängen (Übungsumbau Schritt 5) ----------
  -- Runde nr k hat die Lösung chr(97 + k) ('a', 'b', …). Zeiten mit Zeitzone +01 (Berlin im März, Winterzeit).
  declare
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    t_dachs text := (select token from public.schueler where pseudonym = 'Dachs-03');
    v_s public.schueler := (select s from public.schueler s where s.pseudonym = 'Fuchs-01');
    v_paket uuid;
    v_u1 uuid;
    v_u2 uuid;
    v_u3 uuid;
    v_er uuid := (select id from public.aufgaben where titel = 'T-erklaerung' and owner = c_lk_a);
    v jsonb;
    v_d uuid;
    v_d2 uuid;
    v_nr integer;
    v_erste smallint[];
    v_zweite smallint[];
    v_versuche_vorher bigint := (select count(*) from public.versuche where schueler_id = (select id from public.schueler where pseudonym = 'Fuchs-01'));
    r record;
  begin
    -- Übungen mit 3, 1 und 10 Runden (Lückentext, ★★, ohne Kompetenz = Bereich '')
    insert into public.aufgaben (owner, typ, titel, stufe, runden_je_durchgang, loesung)
    select c_lk_a, 'lueckentext', 'U-' || anz, 2, case when anz = 10 then 6 end,
      jsonb_build_object('runden', (select jsonb_agg(jsonb_build_object('teile', jsonb_build_array(
        jsonb_build_object('t', 'text', 'v', 'Runde'), jsonb_build_object('t', 'luecke', 'id', 0, 'loesungen', jsonb_build_array(chr(96 + k)))))
        order by k) from generate_series(1, anz) k))
    from unnest(array[3, 1, 10]) anz;
    v_u1 := (select id from public.aufgaben where titel = 'U-3' and owner = c_lk_a);
    v_u2 := (select id from public.aufgaben where titel = 'U-1' and owner = c_lk_a);
    v_u3 := (select id from public.aufgaben where titel = 'U-10' and owner = c_lk_a);
    insert into public.pakete (owner, titel, jahrgaenge, zweige) values (c_lk_a, 'P-Uebung', '{7}', '{Realschule}') returning id into v_paket;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values (v_paket, v_u1, 1), (v_paket, v_u2, 2), (v_paket, v_u3, 3), (v_paket, v_er, 4);
    insert into public.zuweisungen (owner, paket_id, klasse_id) values (c_lk_a, v_paket, c_kl_a);
    update public.aufgaben set archiviert = false where id = v_er;  -- in Block 16 archiviert

    -- 17.1 Trigger: Inhalt je Runde ohne Lösung
    v := (select inhalt from public.aufgaben where id = v_u1);
    if jsonb_array_length(v -> 'runden') <> 3 or v::text ~ 'loesungen' then raise exception 'Block 17.1: Inhalt der Runden falsch: %', v; end if;
    n := n + 1;

    -- 17.2 Start: Runden ohne Lösung; nochmal starten = derselbe Durchgang; Erklärseite ist keine Übung
    v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-10 20:00+01');
    v_d := (v ->> 'durchgang')::uuid;
    if v ->> 'status' <> 'offen' or jsonb_array_length(v -> 'runden') <> 3 or v::text ~ 'loesungen' then
      raise exception 'Block 17.2: Start falsch: %', v;
    end if;
    if (public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-10 20:05+01') ->> 'durchgang')::uuid <> v_d then
      raise exception 'Block 17.2: zweiter Start legt neuen Durchgang an';
    end if;
    begin
      perform public.uebung_starten_um(v_s, v_paket, v_er, '2026-03-10 20:05+01');
      raise exception 'Block 17.2: Erklärseite startet als Übung';
    exception when sqlstate '22023' then null;
    end;
    n := n + 1;

    -- 17.3 Runde prüfen: Lösung erst danach; zweimal prüfen ändert nichts; fremde Runde abgelehnt
    v := public.runde_pruefen_um(v_s, v_d, 0, '{"0":"a"}', '2026-03-10 20:10+01');
    if not (v ->> 'richtig')::boolean or v -> 'loesung' <> '{"luecken":[{"id":0,"loesungen":["a"]}]}'::jsonb or (v ->> 'fertig')::boolean then
      raise exception 'Block 17.3: Runde 0 falsch geprüft: %', v;
    end if;
    v := public.runde_pruefen_um(v_s, v_d, 0, '{"0":"falsch"}', '2026-03-10 20:11+01');
    if not (v ->> 'richtig')::boolean or (select jsonb_array_length(ergebnisse) from public.durchgaenge where id = v_d) <> 1 then
      raise exception 'Block 17.3: Runde ließ sich zweimal prüfen: %', v;
    end if;
    begin
      perform public.runde_pruefen_um(v_s, v_d, 7, '{"0":"a"}', '2026-03-10 20:12+01');
      raise exception 'Block 17.3: Runde außerhalb des Durchgangs angenommen';
    exception when sqlstate '22023' then null;
    end;
    -- nach dem Fortsetzen: geprüfte Runde mit Lösung, offene ohne
    v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-10 20:13+01');
    if jsonb_array_length(v -> 'gespielt') <> 1 or (v -> 'runden')::text ~ 'loesungen' then raise exception 'Block 17.3: Fortsetzen falsch: %', v; end if;
    n := n + 1;

    -- 17.4 Ende (2 von 3 richtig, ★★): 20 Münzen, nicht befreundet, ein Versuch, keine Prozente an die App
    v := public.runde_pruefen_um(v_s, v_d, 1, '{"0":"b"}', '2026-03-10 23:58+01');
    v := public.runde_pruefen_um(v_s, v_d, 2, '{"0":"x"}', '2026-03-10 23:59+01');
    if not (v ->> 'fertig')::boolean or (v -> 'abschluss' ->> 'befreundet')::boolean or (v -> 'abschluss' ->> 'muenzen')::int <> 20
       or (v -> 'abschluss')::text ~ 'anteil' then
      raise exception 'Block 17.4: Abschluss falsch: %', v;
    end if;
    if (select count(*) from public.versuche where client_id = v_d and anteil_richtig = 0.667 and not richtig) <> 1 then
      raise exception 'Block 17.4: Versuch für den Lernstand fehlt';
    end if;
    -- Sammelalbum: noch nicht befreundet, also kein Monster
    if public.schueler_album(t_fuchs)::text ~ 'monster' then raise exception 'Block 17.4: Album zeigt ein Monster ohne Freundschaft'; end if;
    n := n + 1;

    -- 17.5 Kalendertag Berlin: 23:59:30 derselbe Tag → morgen; 00:00:30 (UTC noch Vortag) → neuer Durchgang
    v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-10 23:59:30+01');
    if v ->> 'status' <> 'morgen' or v::text ~ 'runden' then raise exception 'Block 17.5: zweiter Durchgang am selben Tag: %', v; end if;
    v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-11 00:00:30+01');
    if v ->> 'status' <> 'offen' then raise exception 'Block 17.5: am nächsten Tag kein Durchgang: %', v; end if;
    v_d := (v ->> 'durchgang')::uuid;
    n := n + 1;

    -- 17.6 Wiederholen, alles richtig: nur Differenz 30 − 20 = 10 und Freundschaft +15
    for v_nr in 0..2 loop
      v := public.runde_pruefen_um(v_s, v_d, v_nr, jsonb_build_object('0', chr(97 + v_nr)), '2026-03-11 08:00+01');
    end loop;
    if not (v -> 'abschluss' ->> 'neu_befreundet')::boolean or (v -> 'abschluss' ->> 'muenzen')::int <> 25 then
      raise exception 'Block 17.6: Münzen beim Verbessern falsch: %', v;
    end if;
    -- Sammelalbum: befreundetes Monster klebt jetzt drin (Standard-Monster Rübchen), fremde Alben nicht
    if not (public.schueler_album(t_fuchs) @> '[{"id":"ruebchen","art":"monster","gesammelt":true}]')
       or public.schueler_album(t_dachs)::text ~ 'monster' then
      raise exception 'Block 17.6: Monster im Sammelalbum falsch';
    end if;
    n := n + 1;

    -- 17.7 nochmal alles richtig: keine Münzen; danach schlechter: bleibt befreundet
    v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-12 08:00+01');
    v_d := (v ->> 'durchgang')::uuid;
    for v_nr in 0..2 loop
      v := public.runde_pruefen_um(v_s, v_d, v_nr, jsonb_build_object('0', chr(97 + v_nr)), '2026-03-12 08:01+01');
    end loop;
    if (v -> 'abschluss' ->> 'muenzen')::int <> 0 or (v -> 'abschluss' ->> 'neu_befreundet')::boolean then
      raise exception 'Block 17.7: Wiederholen bringt Münzen: %', v;
    end if;
    v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-13 08:00+01');
    v_d := (v ->> 'durchgang')::uuid;
    for v_nr in 0..2 loop
      v := public.runde_pruefen_um(v_s, v_d, v_nr, '{"0":"x"}', '2026-03-13 08:01+01');
    end loop;
    if not (v -> 'abschluss' ->> 'befreundet')::boolean or (v -> 'abschluss' ->> 'muenzen')::int <> 0 then
      raise exception 'Block 17.7: Freundschaft geht verloren: %', v;
    end if;
    if (select count(*) from public.muenz_ereignisse where schueler_id = v_s.id and grund = 'freundschaft') <> 1 then
      raise exception 'Block 17.7: Freundschaft mehrfach bezahlt';
    end if;
    n := n + 1;

    -- 17.8 Lernstand: genau ein Versuch je fertigem Durchgang
    if (select count(*) from public.versuche where schueler_id = v_s.id) <> v_versuche_vorher + 4 then
      raise exception 'Block 17.8: % Versuche statt %', (select count(*) from public.versuche where schueler_id = v_s.id), v_versuche_vorher + 4;
    end if;
    n := n + 1;

    -- 17.9 Pool: 10 Runden, 6 je Durchgang; der zweite Durchgang enthält die 4 noch nie gespielten
    v := public.uebung_starten_um(v_s, v_paket, v_u3, '2026-03-10 09:00+01');
    v_d := (v ->> 'durchgang')::uuid;
    v_erste := (select runden from public.durchgaenge where id = v_d);
    if cardinality(v_erste) <> 6 or (select count(distinct x) from unnest(v_erste) x) <> 6 then raise exception 'Block 17.9: Ziehung falsch: %', v_erste; end if;
    foreach v_nr in array v_erste loop
      v := public.runde_pruefen_um(v_s, v_d, v_nr, jsonb_build_object('0', chr(97 + v_nr)), '2026-03-10 09:05+01');
    end loop;
    v := public.uebung_starten_um(v_s, v_paket, v_u3, '2026-03-11 09:00+01');
    v_zweite := (select runden from public.durchgaenge where id = (v ->> 'durchgang')::uuid);
    if not (v_zweite @> array(select x::smallint from generate_series(0, 9) x where x::smallint <> all (v_erste))) then
      raise exception 'Block 17.9: neue Runden nicht bevorzugt: % / %', v_erste, v_zweite;
    end if;
    n := n + 1;

    -- 17.10 Schutz: fremder Token, fremder Durchgang, interne Funktionen, Tabelle
    set local role anon;
    begin
      perform public.uebung_starten(t_dachs, v_paket, v_u2);
      raise exception 'Block 17.10: fremde Schüler:in startet die Übung';
    exception when sqlstate 'P0002' then null;
    end;
    begin
      perform public.runde_pruefen(t_dachs, (v ->> 'durchgang')::uuid, v_zweite[1], '{"0":"a"}');
      raise exception 'Block 17.10: fremde Schüler:in prüft eine Runde';
    exception when sqlstate 'P0002' then null;
    end;
    begin
      perform public.uebung_starten_um(v_s, v_paket, v_u2, now());
      raise exception 'Block 17.10: anon ruft interne Funktion auf';
    exception when insufficient_privilege then null;
    end;
    begin
      perform 1 from public.durchgaenge;
      raise exception 'Block 17.10: anon liest durchgaenge';
    exception when insufficient_privilege then null;
    end;
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if exists (select 1 from public.durchgaenge where schueler_id = v_s.id) then raise exception 'Block 17.10: B sieht Durchgänge von A'; end if;
    reset role;
    n := n + 1;

    -- 17.11 heute (echte Uhr): fertig → morgen; B gibt nichts frei; A gibt frei → neuer Durchgang
    set local role anon;
    v := public.uebung_starten(t_fuchs, v_paket, v_u2);
    v := public.runde_pruefen(t_fuchs, (v ->> 'durchgang')::uuid, 0, '{"0":"a"}');
    if public.uebung_starten(t_fuchs, v_paket, v_u2) ->> 'status' <> 'morgen' then raise exception 'Block 17.11: heute nochmal erlaubt'; end if;
    if not (public.schueler_start(t_fuchs) -> 'pakete' @> jsonb_build_array(jsonb_build_object('aufgaben',
        jsonb_build_array(jsonb_build_object('id', v_u2, 'morgen', true, 'befreundet', true))))) then
      raise exception 'Block 17.11: Startseite zeigt morgen/befreundet nicht';
    end if;
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if public.versuch_freigeben(array[v_s.id], v_u2) <> 0 then raise exception 'Block 17.11: B gibt Versuch von A frei'; end if;
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if public.versuch_freigeben(array[v_s.id], null) <> 1 then raise exception 'Block 17.11: Freigabe wirkt nicht'; end if;
    reset role;
    set local role anon;
    v := public.uebung_starten(t_fuchs, v_paket, v_u2);
    if v ->> 'status' <> 'offen' then raise exception 'Block 17.11: nach Freigabe kein neuer Durchgang: %', v; end if;
    v_d := (v ->> 'durchgang')::uuid;
    reset role;
    n := n + 1;

    -- 17.12 Lehrkraft ändert die Übung: offener Durchgang beginnt neu, alte Runde wird abgelehnt
    -- im Test läuft alles in einer Transaktion (now() bleibt gleich): spätere Änderung nachstellen
    alter table public.aufgaben disable trigger aufgabe_vorbereiten;
    update public.aufgaben set titel = 'U-1 geändert', geaendert_am = geaendert_am + interval '1 minute' where id = v_u2;
    alter table public.aufgaben enable trigger aufgabe_vorbereiten;
    set local role anon;
    v := public.uebung_starten(t_fuchs, v_paket, v_u2);
    v_d2 := (v ->> 'durchgang')::uuid;
    if v_d2 = v_d then raise exception 'Block 17.12: alter Durchgang nach Änderung weitergeführt'; end if;
    begin
      perform public.runde_pruefen(t_fuchs, v_d, 0, '{"0":"a"}');
      raise exception 'Block 17.12: Runde aus verworfenem Durchgang angenommen';
    exception when sqlstate 'P0002' then null;
    end;
    reset role;
    n := n + 1;

    -- 17.13 Jazz 2026-11-17: kein automatischer Sterne-Aufstieg mehr, die Stufe bleibt stehen
    -- (die ★★-Aufgaben aus Block 6 vorher entfernen, sonst zählen sie mit)
    delete from public.versuche where schueler_id = v_s.id and aufgabe_id in (select id from public.aufgaben where owner = c_lk_a and titel like 'T-%');
    -- Fuchs hat hier keine Stufe mehr im Bereich ''; für den Test auf ★★ setzen
    insert into public.schueler_stufen (schueler_id, owner, bereich, stufe) values (v_s.id, c_lk_a, '', 2)
      on conflict (schueler_id, bereich) do update set stufe = 2;
    perform public.stufen_aktualisieren(v_s);
    if (select stufe from public.schueler_stufen where schueler_id = v_s.id and bereich = '') is distinct from 2::smallint then
      raise exception 'Block 17.13: automatischer Aufstieg läuft noch';
    end if;
    n := n + 1;

    -- 17.15 Gießen (Jazz 2026-11-13): fertige Übung +1 je richtiger Runde, mindestens +1, auch ohne neue Münzen
    declare
      v_p public.pflanzungen;
      v_w0 integer;
      v_w1 integer;
    begin
      delete from public.pflanzungen where schueler_id = v_s.id and feld = 11;
      insert into public.pflanzungen (schueler_id, feld, sorte, gepflanzt_am) values (v_s.id, 11, 'kuerbis', '2026-03-01 08:00+01')
      returning * into v_p;
      v_w0 := public.wachstum(v_p);
      -- U-3 ist schon befreundet: 2 von 3 richtig bringt keine Münzen, gießt aber +2
      v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-14 08:00+01');
      v_d := (v ->> 'durchgang')::uuid;
      for v_nr in 0..2 loop
        v := public.runde_pruefen_um(v_s, v_d, v_nr, jsonb_build_object('0', case when v_nr = 2 then 'x' else chr(97 + v_nr) end), '2026-03-14 08:01+01');
      end loop;
      v_w1 := public.wachstum(v_p);
      if v_w1 - v_w0 <> 2 or (v -> 'abschluss' ->> 'muenzen')::int <> 0 then
        raise exception 'Block 17.15: Übung gießt % statt 2 (Münzen %)', v_w1 - v_w0, v -> 'abschluss' ->> 'muenzen';
      end if;
      -- alles falsch: trotzdem +1
      v := public.uebung_starten_um(v_s, v_paket, v_u1, '2026-03-15 08:00+01');
      v_d := (v ->> 'durchgang')::uuid;
      for v_nr in 0..2 loop
        v := public.runde_pruefen_um(v_s, v_d, v_nr, '{"0":"x"}', '2026-03-15 08:01+01');
      end loop;
      if public.wachstum(v_p) - v_w1 <> 1 then raise exception 'Block 17.15: falsche Übung gießt nicht mindestens 1'; end if;
      -- Lehrkraft-Münzen gießen nicht
      insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values (v_s.id, 'lehrkraft', 'test-giessen', 10);
      if public.wachstum(v_p) - v_w1 <> 1 then raise exception 'Block 17.15: Lehrkraft-Münzen gießen'; end if;
    end;
    n := n + 1;

    -- 17.14 Zurücksetzen löscht auch die Durchgänge
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.ergebnisse_zuruecksetzen(array[v_s.id]);
    reset role;
    if exists (select 1 from public.durchgaenge where schueler_id = v_s.id) then raise exception 'Block 17.14: Durchgänge bleiben nach Zurücksetzen'; end if;
    n := n + 1;
  end;

  -- Block 18: Spielfigur (Übungsumbau, Jazz 2026-11-13)
  declare
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
  begin
    if (public.schueler_start(t_fuchs) ->> 'figur') <> 'gruen' then raise exception 'Block 18.1: Standardfigur ist nicht Grün'; end if;
    set local role anon;
    perform public.figur_waehlen(t_fuchs, 'katze');
    reset role;
    if (public.schueler_start(t_fuchs) ->> 'figur') <> 'katze' then raise exception 'Block 18.2: Figur wurde nicht gespeichert'; end if;
    begin
      perform public.figur_waehlen(t_fuchs, 'drache');
      raise exception 'Block 18.3: unbekannte Figur angenommen';
    exception when invalid_parameter_value then null;
    end;
    begin
      perform public.figur_waehlen('falscher-token-falscher-token-xx', 'blau');
      raise exception 'Block 18.4: falscher Token angenommen';
    exception when others then
      if sqlerrm like 'Block 18%' then raise; end if;
    end;
    n := n + 1;
  end;

  -- Block 19: Diktat und Fallende Wörter als Übung (Lehrkraftseite Teilaufgabe 3, Jazz 2026-11-15)
  declare
    v_s public.schueler := (select s from public.schueler s where s.pseudonym = 'Fuchs-01');
    v_paket uuid;
    v_ab uuid;
    v_merk uuid;
    v_fall uuid;
    v jsonb;
    v_d uuid;
    r jsonb;
  begin
    insert into public.aufgaben (owner, typ, titel, stufe, loesung) values
      (c_lk_a, 'diktat', 'D19-ab', 1, '{"runden":[{"modus":"abschreiben","text":"Wir gehen heute.","saetze":["Wir gehen heute."],"teile":[]}]}'),
      (c_lk_a, 'diktat', 'D19-merk', 1, '{"runden":[{"modus":"merken","text":"Ja.","saetze":["Ja."],"teile":[]},{"modus":"merken","text":"Der Hund bellt laut.","saetze":["Der Hund bellt laut."],"teile":[]}]}'),
      (c_lk_a, 'fallende_woerter', 'F19', 1, '{"runden":[{"wort":"Hund","teile":[]},{"wort":"Katze","teile":[]},{"wort":"Maus","teile":[]}]}');
    v_ab := (select id from public.aufgaben where titel = 'D19-ab' and owner = c_lk_a);
    v_merk := (select id from public.aufgaben where titel = 'D19-merk' and owner = c_lk_a);
    v_fall := (select id from public.aufgaben where titel = 'F19' and owner = c_lk_a);
    insert into public.pakete (owner, titel, jahrgaenge, zweige) values (c_lk_a, 'P-19', '{7}', '{Realschule}') returning id into v_paket;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values (v_paket, v_ab, 1), (v_paket, v_merk, 2), (v_paket, v_fall, 3);
    insert into public.zuweisungen (owner, paket_id, klasse_id) values (c_lk_a, v_paket, c_kl_a);

    -- 19.1 Abschreiben: 1 Fehler bei 16 Zeichen = 93,75 % → Runde nicht richtig, nicht befreundet
    v := public.uebung_starten_um(v_s, v_paket, v_ab, '2026-04-01 08:00+02');
    v_d := (v ->> 'durchgang')::uuid;
    v := public.runde_pruefen_um(v_s, v_d, 0, '{"fehler":[0]}', '2026-04-01 08:01+02');
    if (v ->> 'richtig')::boolean or (v -> 'abschluss' ->> 'befreundet')::boolean then raise exception 'Block 19.1: 93,75 %% zählt als geschafft: %', v; end if;
    v := public.uebung_starten_um(v_s, v_paket, v_ab, '2026-04-02 08:00+02');
    v := public.runde_pruefen_um(v_s, (v ->> 'durchgang')::uuid, 0, '{"fehler":[]}', '2026-04-02 08:01+02');
    if not (v ->> 'richtig')::boolean or not (v -> 'abschluss' ->> 'befreundet')::boolean then raise exception 'Block 19.1: fehlerfrei nicht befreundet: %', v; end if;
    n := n + 1;

    -- 19.2 Merkdiktat: jeder Teil eine Runde; Herz nur ganz richtig; Genauigkeit über alle Zeichen (2 + 20) / 23 ≥ 95 %
    v := public.uebung_starten_um(v_s, v_paket, v_merk, '2026-04-01 09:00+02');
    v_d := (v ->> 'durchgang')::uuid;
    if jsonb_array_length(v -> 'runden') <> 2 or (v -> 'runden' -> 0 ->> 'nr')::int <> 0 then raise exception 'Block 19.2: Teile nicht als Runden: %', v; end if;
    v := public.runde_pruefen_um(v_s, v_d, 0, '{"0":"Je."}', '2026-04-01 09:01+02');
    if (v ->> 'richtig')::boolean then raise exception 'Block 19.2: Teil mit Fehler trifft'; end if;
    v := public.runde_pruefen_um(v_s, v_d, 1, '{"0":"Der Hund bellt laut."}', '2026-04-01 09:02+02');
    if not (v ->> 'richtig')::boolean or not (v -> 'abschluss' ->> 'befreundet')::boolean
       or (select anteil from public.durchgaenge where id = v_d) <> 0.957 then
      raise exception 'Block 19.2: Genauigkeit nicht über alle Zeichen: % / %', v, (select anteil from public.durchgaenge where id = v_d);
    end if;
    n := n + 1;

    -- 19.3 Fallende Wörter: Inhalt = nur das Wort; ohne Fehltaste richtig, Fehltaste oder gelandet falsch
    v := public.uebung_starten_um(v_s, v_paket, v_fall, '2026-04-01 10:00+02');
    v_d := (v ->> 'durchgang')::uuid;
    if jsonb_array_length(v -> 'runden') <> 3 or v -> 'runden' -> 0 -> 'inhalt' ->> 'wort' is null then raise exception 'Block 19.3: Start falsch: %', v; end if;
    for r in select * from jsonb_array_elements(v -> 'runden') loop
      v := public.runde_pruefen_um(v_s, v_d, (r ->> 'nr')::int,
        case r -> 'inhalt' ->> 'wort' when 'Hund' then '{"fehler":0}' when 'Katze' then '{"fehler":2}' else '{"fehler":0,"gelandet":true}' end::jsonb,
        '2026-04-01 10:01+02');
      if (v ->> 'richtig')::boolean <> (r -> 'inhalt' ->> 'wort' = 'Hund') then raise exception 'Block 19.3: % falsch geprüft: %', r, v; end if;
    end loop;
    if (select anteil from public.durchgaenge where id = v_d) <> 0.333 or (v -> 'abschluss' ->> 'befreundet')::boolean then
      raise exception 'Block 19.3: Abschluss falsch: %', v;
    end if;
    begin
      insert into public.aufgaben (owner, typ, titel, loesung) values (c_lk_a, 'fallende_woerter', 'F-leer', '{"runden":[{"wort":" "}]}');
      raise exception 'Block 19.3: leeres Wort angenommen';
    exception when sqlstate '22023' then null;
    end;
    n := n + 1;
  end;

  -- Block 20: Formate pro Runde, Reihenfolge, Merkdiktat-Grenze, ohne Monster (Jazz 2026-11-15)
  declare
    v_s public.schueler := (select s from public.schueler s where s.pseudonym = 'Fuchs-01');
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    v_paket uuid;
    v_mix uuid;
    v_reihe uuid;
    v_merk uuid;
    v jsonb;
    v_d uuid;
  begin
    insert into public.aufgaben (owner, typ, titel, stufe, monster, runden_je_durchgang, spiel, loesung) values
      (c_lk_a, 'lueckentext', 'M20-mix', 1, 'kein', 6, '{"reihenfolge":true}',
       '{"runden":[{"teile":[{"t":"luecke","id":0,"loesungen":["a"]}]},
                   {"typ":"auswahl","teile":[{"t":"auswahl","id":0,"optionen":["x","y"],"richtig":[1]}]}]}'),
      (c_lk_a, 'lueckentext', 'M20-reihe', 1, 'ruebchen', 5, '{"reihenfolge":true}',
       (select jsonb_build_object('runden', jsonb_agg(jsonb_build_object('teile', jsonb_build_array(
          jsonb_build_object('t', 'luecke', 'id', 0, 'loesungen', jsonb_build_array(chr(96 + k))))) order by k))
        from generate_series(1, 5) k)),
      (c_lk_a, 'diktat', 'M20-merk', 1, 'ruebchen', 6, '{"teil_grenze":60}',
       '{"runden":[{"modus":"merken","text":"Ja.","saetze":["Ja."],"teile":[]}]}');
    v_mix := (select id from public.aufgaben where titel = 'M20-mix' and owner = c_lk_a);
    v_reihe := (select id from public.aufgaben where titel = 'M20-reihe' and owner = c_lk_a);
    v_merk := (select id from public.aufgaben where titel = 'M20-merk' and owner = c_lk_a);
    insert into public.pakete (owner, titel, jahrgaenge, zweige) values (c_lk_a, 'P-20', '{7}', '{Realschule}') returning id into v_paket;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values (v_paket, v_mix, 1), (v_paket, v_reihe, 2), (v_paket, v_merk, 3);
    insert into public.zuweisungen (owner, paket_id, klasse_id) values (c_lk_a, v_paket, c_kl_a);

    -- 20.1 Format pro Runde: Inhalt nennt das Format, ohne Lösung; Runde 2 wird als Auswahl geprüft
    v := (select inhalt from public.aufgaben where id = v_mix);
    if v -> 'runden' -> 1 ->> 'typ' <> 'auswahl' or v -> 'runden' -> 0 ->> 'typ' <> 'lueckentext' or v::text ~ 'richtig|loesungen' then
      raise exception 'Block 20.1: Inhalt je Runde falsch: %', v;
    end if;
    v := public.uebung_starten_um(v_s, v_paket, v_mix, '2026-05-01 08:00+02');
    v_d := (v ->> 'durchgang')::uuid;
    v := public.runde_pruefen_um(v_s, v_d, 0, '{"0":"a"}', '2026-05-01 08:01+02');
    v := public.runde_pruefen_um(v_s, v_d, 1, '{"0":[1]}', '2026-05-01 08:02+02');
    if not (v ->> 'richtig')::boolean or v -> 'loesung' <> '{"luecken":[{"id":0,"loesungen":["y"]}]}'::jsonb then
      raise exception 'Block 20.1: Auswahl-Runde falsch geprüft: %', v;
    end if;
    begin
      insert into public.aufgaben (owner, typ, titel, loesung) values (c_lk_a, 'lueckentext', 'M20-falsch', '{"runden":[{"typ":"diktat","teile":[]}]}');
      raise exception 'Block 20.1: Diktat als Runde angenommen';
    exception when sqlstate '22023' then null;
    end;
    n := n + 1;

    -- 20.2 ohne Monster: befreundet zählt, aber nicht im Sammelalbum
    if not (v -> 'abschluss' ->> 'befreundet')::boolean then raise exception 'Block 20.2: ohne Monster nicht geschafft: %', v; end if;
    if public.schueler_album(t_fuchs) @> '[{"id":"kein","art":"monster"}]' then raise exception 'Block 20.2: „kein“ im Sammelalbum'; end if;
    n := n + 1;

    -- 20.3 Reihenfolge der Lehrkraft
    v := public.uebung_starten_um(v_s, v_paket, v_reihe, '2026-05-01 09:00+02');
    if (select runden from public.durchgaenge where id = (v ->> 'durchgang')::uuid) <> '{0,1,2,3,4}'::smallint[] then
      raise exception 'Block 20.3: Runden nicht in Reihenfolge: %', v -> 'runden';
    end if;
    n := n + 1;

    -- 20.4 Merkdiktat-Grenze 60 %: „Je.“ statt „Ja.“ (2/3) trifft
    v := public.uebung_starten_um(v_s, v_paket, v_merk, '2026-05-01 10:00+02');
    v := public.runde_pruefen_um(v_s, (v ->> 'durchgang')::uuid, 0, '{"0":"Je."}', '2026-05-01 10:01+02');
    if not (v ->> 'richtig')::boolean then raise exception 'Block 20.4: Grenze 60 %% nicht beachtet: %', v; end if;
    n := n + 1;
  end;

  -- Block 21: Monster auf der Farm (Jazz 2026-11-15)
  declare
    v_s public.schueler := (select s from public.schueler s where s.pseudonym = 'Eule-02');
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v_paket uuid;
    v jsonb;
    v_u uuid;
    v_samen_vorher bigint;
    k integer;
  begin
    insert into public.aufgaben (owner, typ, titel, stufe, monster, loesung)
    select c_lk_a, 'lueckentext', 'F21-' || i, 1, 'maus', '{"runden":[{"teile":[{"t":"luecke","id":0,"loesungen":["a"]}]}]}'
    from generate_series(1, 4) i;
    insert into public.pakete (owner, titel, jahrgaenge, zweige) values (c_lk_a, 'P-21', '{7}', '{Realschule}') returning id into v_paket;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position)
    select v_paket, id, row_number() over (order by titel) from public.aufgaben where owner = c_lk_a and titel like 'F21-%';
    insert into public.zuweisungen (owner, paket_id, klasse_id) values (c_lk_a, v_paket, c_kl_a);

    -- 21.1 drei Freundschaften reichen nicht, die vierte holt die Maus auf die Farm (mit Willkommens-Fenster)
    for k in 1..4 loop
      v_u := (select id from public.aufgaben where owner = c_lk_a and titel = 'F21-' || k);
      v := public.uebung_starten_um(v_s, v_paket, v_u, '2026-06-01 08:00+02');
      perform public.runde_pruefen_um(v_s, (v ->> 'durchgang')::uuid, 0, '{"0":"a"}', '2026-06-01 08:01+02');
      if k = 3 and cardinality(public.monster_kandidaten(v_s)) <> 0 then raise exception 'Block 21.1: Monster schon nach 3 Freundschaften'; end if;
    end loop;
    set local role anon;
    v := public.schueler_farm(t_eule);
    reset role;
    if v ->> 'monster' <> 'maus' or not (v ->> 'monster_neu')::boolean or v -> 'monster_wahl' <> '["maus"]' then
      raise exception 'Block 21.1: Maus zieht nicht ein: %', v - 'pflanzen' - 'samen';
    end if;
    n := n + 1;

    -- 21.2 fälliger Samen liegt beim Monster; Einsammeln macht daraus einen Samen zum Pflanzen
    update public.schueler set monster_geschenk_am = public.heute() - 8 where id = v_s.id;
    set local role anon;
    v := public.schueler_farm(t_eule);
    if (select count(*) from jsonb_array_elements(v -> 'liegen') x where x ->> 'bei' = 'monster:maus') <> 1 then
      raise exception 'Block 21.2: kein Samen beim Monster: %', v -> 'liegen';
    end if;
    v := public.schueler_farm(t_eule);
    if (select count(*) from jsonb_array_elements(v -> 'liegen') x where x ->> 'bei' = 'monster:maus') <> 1 then
      raise exception 'Block 21.2: zweimal Samen am selben Tag';
    end if;
    reset role;
    select count(*) into v_samen_vorher from public.besitz where schueler_id = v_s.id;
    set local role anon;
    v := public.einsammeln(t_eule, (select (x ->> 'id')::uuid from jsonb_array_elements(v -> 'liegen') x where x ->> 'bei' = 'monster:maus'));
    reset role;
    if (select count(*) from public.besitz where schueler_id = v_s.id) <> v_samen_vorher + 1 or v -> 'liegen' @> '[{"bei":"monster:maus"}]' then
      raise exception 'Block 21.2: Samen nicht eingesammelt: %', v -> 'liegen';
    end if;
    n := n + 1;

    -- 21.3 Wählen: nur Monster mit 4 Freundschaften; dasselbe wählen schließt das Willkommens-Fenster
    set local role anon;
    begin
      perform public.farm_monster_waehlen(t_eule, 'gespenst');
      raise exception 'Block 21.3: fremdes Monster gewählt';
    exception when sqlstate 'P0001' then null;
    end;
    v := public.farm_monster_waehlen(t_eule, 'maus');
    reset role;
    if (v ->> 'monster_neu')::boolean then raise exception 'Block 21.3: Willkommen bleibt offen'; end if;
    n := n + 1;
  end;

  -- ---------- Block 22: Gemischt (Anweisung/Tipp je Runde) und Multiple Choice (Jazz 2026-11-16) ----------
  declare
    v_mc uuid;
    v jsonb;
  begin
    insert into public.aufgaben (owner, typ, titel, loesung) values (c_lk_a, 'lueckentext', 'M22-gemischt',
      '{"gemischt":true,"runden":[
         {"typ":"lueckentext","anweisung":"Ergänze.","hinweis":"Denk an dass.","teile":[{"t":"luecke","id":0,"loesungen":["dass"]}]},
         {"typ":"ueberarbeiten","anweisung":" ","teile":[{"t":"versionen","id":0,"kontext":"Welche sind Nomen?","optionen":["Hund","laufen","Haus"],"richtig":[0,2],"hinweise":["","",""]}]}]}')
      returning id into v_mc;
    v := (select inhalt from public.aufgaben where id = v_mc);
    -- 22.1 Anweisung und Tipp der Runde gehen mit, leere fallen weg
    if v -> 'runden' -> 0 ->> 'anweisung' <> 'Ergänze.' or v -> 'runden' -> 0 ->> 'hinweis' <> 'Denk an dass.' or v -> 'runden' -> 1 ? 'anweisung' then
      raise exception 'Block 22.1: Anweisung/Tipp je Runde falsch: %', v;
    end if;
    n := n + 1;
    -- 22.2 Multiple Choice: „mehrfach“, aber weder richtig noch Lösungen
    if not (v -> 'runden' -> 1 -> 'teile' -> 0 ->> 'mehrfach')::boolean or v::text ~ 'richtig|loesungen|dass"' then
      raise exception 'Block 22.2: Multiple Choice verrät zu viel: %', v;
    end if;
    n := n + 1;
    -- 22.3 zu lange Anweisung wird abgelehnt
    begin
      update public.aufgaben set loesung = jsonb_set(loesung, '{runden,0,anweisung}', to_jsonb(repeat('x', 501))) where id = v_mc;
      raise exception 'Block 22.3: 501 Zeichen angenommen';
    exception when sqlstate '22023' then null;
    end;
    n := n + 1;
  end;

  -- ---------- Block 23: Zuteilen und Herausnehmen auf der Klassenseite (Jazz 2026-11-18) ----------
  declare
    v_p uuid;
    v_u uuid;
    v_fuchs uuid := (select id from public.schueler where pseudonym = 'Fuchs-01');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    t_neu text;
    v_zahl integer;
  begin
    insert into public.aufgaben (owner, typ, titel, stufe, loesung)
    values (c_lk_a, 'lueckentext', 'Z23', 1, '{"runden":[{"teile":[{"t":"luecke","id":0,"loesungen":["a"]}]}]}') returning id into v_u;
    insert into public.pakete (owner, titel) values (c_lk_a, 'P-23') returning id into v_p;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values (v_p, v_u, 1);

    -- 23.1 ganze Klasse: alle sehen das Paket
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.zuteilen(array[v_p], c_kl_a, null);
    set local role anon;
    if (select count(*) from jsonb_array_elements(public.schueler_start(t_fuchs) -> 'pakete') x where x ->> 'id' = v_p::text) <> 1 then
      raise exception 'Block 23.1: Klassen-Zuteilung nicht sichtbar';
    end if;
    n := n + 1;

    -- 23.2 ein Kind herausnehmen: es sieht nichts mehr und kann nicht starten, die Klasse behält das Paket
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.herausnehmen(v_p, c_kl_a, array[v_fuchs]);
    set local role anon;
    if (select count(*) from jsonb_array_elements(public.schueler_start(t_fuchs) -> 'pakete') x where x ->> 'id' = v_p::text) <> 0
       or (select count(*) from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ->> 'id' = v_p::text) <> 1 then
      raise exception 'Block 23.2: Herausnehmen für ein Kind wirkt falsch';
    end if;
    reset role;
    begin
      perform public.zugewiesene_aufgabe((select s from public.schueler s where s.id = v_fuchs), v_p, v_u);
      raise exception 'Block 23.2: herausgenommenes Kind darf starten';
    exception when sqlstate 'P0002' then null;
    end;
    n := n + 1;

    -- 23.3 alle angetippt = ganze Klasse, ersetzt die alte Zuteilung; ein neues Kind bekommt sie mit
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.zuteilen(array[v_p], c_kl_a, (select array_agg(id) from public.schueler where klasse_id = c_kl_a));
    insert into public.schueler (klasse_id, pseudonym) values (c_kl_a, 'Neu-23') returning token into t_neu;
    select count(*) into v_zahl from public.zuweisungen where paket_id = v_p and entfernt_am is null;
    if v_zahl <> 1 or not exists (select 1 from public.zuweisungen where paket_id = v_p and entfernt_am is null and klasse_id = c_kl_a) then
      raise exception 'Block 23.3: nicht genau eine Klassen-Zuteilung (%)', v_zahl;
    end if;
    set local role anon;
    if (select count(*) from jsonb_array_elements(public.schueler_start(t_fuchs) -> 'pakete') x where x ->> 'id' = v_p::text) <> 1
       or (select count(*) from jsonb_array_elements(public.schueler_start(t_neu) -> 'pakete') x where x ->> 'id' = v_p::text) <> 1 then
      raise exception 'Block 23.3: Fuchs oder neues Kind sieht das Paket nicht';
    end if;
    n := n + 1;

    -- 23.4 nur ein Kind angetippt: Einzel-Zuteilung, das Kind sieht das Paket genau einmal
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.zuteilen(array[v_p], c_kl_a, array[v_fuchs]);
    if not exists (select 1 from public.zuweisungen where paket_id = v_p and entfernt_am is null and schueler_id = v_fuchs)
       or not exists (select 1 from public.zuweisungen where paket_id = v_p and entfernt_am is null and klasse_id = c_kl_a) then
      raise exception 'Block 23.4: Einzel- oder Klassen-Zuteilung fehlt';
    end if;
    set local role anon;
    if (select count(*) from jsonb_array_elements(public.schueler_start(t_fuchs) -> 'pakete') x where x ->> 'id' = v_p::text) <> 1
       or (select count(*) from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ->> 'id' = v_p::text) <> 1 then
      raise exception 'Block 23.4: Paket doppelt oder fehlt';
    end if;
    n := n + 1;

    -- 23.5 ganze Klasse herausnehmen: niemand sieht es, der Verlauf bleibt (nichts gelöscht)
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.herausnehmen(v_p, c_kl_a, null);
    if exists (select 1 from public.zuweisungen where paket_id = v_p and entfernt_am is null)
       or (select count(*) from public.zuweisungen where paket_id = v_p) <> 3 then
      raise exception 'Block 23.5: Herausnehmen löscht oder lässt etwas übrig';
    end if;
    set local role anon;
    if (select count(*) from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ->> 'id' = v_p::text) <> 0 then
      raise exception 'Block 23.5: Paket nach Herausnehmen noch sichtbar';
    end if;
    n := n + 1;

    -- 23.6 fremde Lehrkraft: kann nicht zuteilen, sieht keine Einzel-Angaben, Herausnehmen wirkt nicht
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin
      perform public.zuteilen(array[v_p], c_kl_a, null);
      raise exception 'Block 23.6: fremde Klasse zugeteilt';
    exception when sqlstate 'P0002' then null;
    end;
    if exists (select 1 from public.zuweisung_einzeln) or public.herausnehmen(v_p, c_kl_a, null) <> 0 then
      raise exception 'Block 23.6: fremde Lehrkraft sieht oder ändert Zuteilungen';
    end if;
    -- 23.7 ohne Anmeldung kein Zuteilen
    set local role anon;
    begin
      perform public.zuteilen(array[v_p], c_kl_a, null);
      raise exception 'Block 23.7: anon darf zuteilen';
    exception when insufficient_privilege then null;
    end;
    reset role;
    n := n + 2;
  end;

  -- ---------- Block 24: Hausaufgaben anlegen, ändern, freigeben, neu geben (Jazz 2026-11-18) ----------
  declare
    v_p uuid;
    v_u uuid;
    v_z uuid;
    v_neu uuid;
    v_fuchs uuid := (select id from public.schueler where pseudonym = 'Fuchs-01');
    v_eule uuid := (select id from public.schueler where pseudonym = 'Eule-02');
    t_fuchs text := (select token from public.schueler where pseudonym = 'Fuchs-01');
    v_kinder integer;
  begin
    insert into public.aufgaben (owner, typ, titel, stufe, loesung)
    values (c_lk_a, 'lueckentext', 'Z24', 1, '{"runden":[{"teile":[{"t":"luecke","id":0,"loesungen":["a"]}]}]}') returning id into v_u;
    insert into public.pakete (owner, titel) values (c_lk_a, 'P-24') returning id into v_p;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values (v_p, v_u, 1);
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.zuteilen(array[v_p], c_kl_a, null);
    select id into v_z from public.zuweisungen where paket_id = v_p and entfernt_am is null;

    -- 24.1 anlegen: Frist in der Vergangenheit geht nicht, sonst Frist und Versuche an der Zuteilung
    begin
      perform public.hausaufgabe_machen(v_p, c_kl_a, now() - interval '1 hour', 2::smallint);
      raise exception 'Block 24.1: Frist in der Vergangenheit angenommen';
    exception when sqlstate '22023' then null;
    end;
    v_kinder := public.hausaufgabe_machen(v_p, c_kl_a, now() + interval '1 day', 2::smallint); -- eigene Zeile: OR-Reihenfolge ist nicht fest
    if v_kinder <> 1
       or not exists (select 1 from public.zuweisungen where id = v_z and hausaufgabe_ab is not null and versuche_erlaubt = 2) then
      raise exception 'Block 24.1: Hausaufgabe nicht angelegt';
    end if;
    n := n + 1;

    -- 24.2 laufende Hausaufgabe nicht doppelt anlegen
    begin
      perform public.hausaufgabe_machen(v_p, c_kl_a, now() + interval '2 days', null);
      raise exception 'Block 24.2: laufende Hausaufgabe doppelt angelegt';
    exception when sqlstate '22023' then null;
    end;
    n := n + 1;

    -- 24.3 eigene Frist für ein Kind; „für alle“ ändert Frist und Versuche und hebt die eigene Frist auf
    perform public.hausaufgabe_aendern(v_p, c_kl_a, now() + interval '3 days', null, array[v_fuchs]);
    if not exists (select 1 from public.zuweisung_einzeln where zuweisung_id = v_z and schueler_id = v_fuchs and frist > now() + interval '2 days') then
      raise exception 'Block 24.3: eigene Frist fehlt';
    end if;
    perform public.hausaufgabe_aendern(v_p, c_kl_a, now() + interval '2 days', 3::smallint, null);
    if not exists (select 1 from public.zuweisungen where id = v_z and versuche_erlaubt = 3 and frist > now() + interval '1 day')
       or exists (select 1 from public.zuweisung_einzeln where zuweisung_id = v_z and frist is not null) then
      raise exception 'Block 24.3: Ändern für alle wirkt falsch';
    end if;
    n := n + 1;

    -- 24.4 neues Kind: „für alle“ gibt auch ihm die Frist
    insert into public.schueler (klasse_id, pseudonym, erstellt_am) values (c_kl_a, 'Neu-24', now() + interval '1 second') returning id into v_neu;
    perform public.hausaufgabe_aendern(v_p, c_kl_a, now() + interval '4 days', 3::smallint, null);
    if not exists (select 1 from public.zuweisung_einzeln where zuweisung_id = v_z and schueler_id = v_neu and frist > now() + interval '3 days')
       or exists (select 1 from public.zuweisung_einzeln where zuweisung_id = v_z and schueler_id <> v_neu and frist is not null) then
      raise exception 'Block 24.4: Frist für neues Kind falsch';
    end if;
    n := n + 1;

    -- 24.5 freigeben für ein Kind, dann für alle; neu geben für alle (löscht nichts)
    perform public.hausaufgabe_freigeben(v_p, c_kl_a, array[v_eule]);
    if not exists (select 1 from public.zuweisung_einzeln where zuweisung_id = v_z and schueler_id = v_eule and freigegeben_am is not null)
       or exists (select 1 from public.zuweisungen where id = v_z and freigegeben_am is not null) then
      raise exception 'Block 24.5: Freigabe für ein Kind falsch';
    end if;
    select count(*) into v_kinder from public.schueler where klasse_id = c_kl_a;
    if public.hausaufgabe_neustart(v_p, c_kl_a, null) <> v_kinder then
      raise exception 'Block 24.5: Neustart zählt falsch';
    end if;
    if (select count(*) from public.zuweisung_einzeln where zuweisung_id = v_z and neustart_ab is not null) <> v_kinder then
      raise exception 'Block 24.5: Neustart nicht für alle Kinder';
    end if;
    perform public.hausaufgabe_freigeben(v_p, c_kl_a, null);
    if not exists (select 1 from public.zuweisungen where id = v_z and freigegeben_am is not null) then
      raise exception 'Block 24.5: Freigabe für alle fehlt';
    end if;
    n := n + 1;

    -- 24.6 nach der Freigabe neu anlegen: alte Zuteilung bleibt als Verlauf, herausgenommenes Kind bleibt draußen
    perform public.herausnehmen(v_p, c_kl_a, array[v_fuchs]);
    perform public.hausaufgabe_machen(v_p, c_kl_a, now() + interval '1 day', null);
    if not exists (select 1 from public.zuweisungen where id = v_z and entfernt_am is not null)
       or (select count(*) from public.zuweisungen where paket_id = v_p and entfernt_am is null and hausaufgabe_ab is not null and versuche_erlaubt is null) <> 1
       or exists (select 1 from public.hausaufgabe_kinder(v_p, c_kl_a, array[v_fuchs])) then
      raise exception 'Block 24.6: neue Hausaufgabe nach Freigabe falsch';
    end if;
    set local role anon;
    if (select count(*) from jsonb_array_elements(public.schueler_start(t_fuchs) -> 'pakete') x where x ->> 'id' = v_p::text) <> 0 then
      raise exception 'Block 24.6: herausgenommenes Kind sieht die neue Hausaufgabe';
    end if;
    n := n + 1;

    -- 24.7 fremde Lehrkraft und ohne Anmeldung: nichts
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin
      perform public.hausaufgabe_machen(v_p, c_kl_a, now() + interval '1 day', null);
      raise exception 'Block 24.7: fremde Lehrkraft legt Hausaufgabe an';
    exception when sqlstate 'P0002' then null;
    end;
    if public.hausaufgabe_neustart(v_p, c_kl_a, null) <> 0 or public.hausaufgabe_freigeben(v_p, c_kl_a, null) <> 0 then
      raise exception 'Block 24.7: fremde Lehrkraft ändert Hausaufgabe';
    end if;
    set local role anon;
    begin
      perform public.hausaufgabe_neustart(v_p, c_kl_a, null);
      raise exception 'Block 24.7: anon darf neu geben';
    exception when insufficient_privilege then null;
    end;
    reset role;
    n := n + 1;
  end;

  -- ---------- Block 25: Hausaufgaben auf der Schülerseite (Jazz 2026-11-18) ----------
  declare
    v_p uuid;
    v_a uuid;
    v_b uuid;
    v_z uuid;
    v_s public.schueler;
    v_neu public.schueler;
    t_eule text := (select token from public.schueler where pseudonym = 'Eule-02');
    v jsonb;
    v_pk jsonb;
    k integer;
  begin
    select * into v_s from public.schueler where pseudonym = 'Eule-02';
    insert into public.aufgaben (owner, typ, titel, stufe, loesung)
    values (c_lk_a, 'lueckentext', 'Z25a', 1, '{"runden":[{"teile":[{"t":"luecke","id":0,"loesungen":["a"]}]}]}') returning id into v_a;
    insert into public.aufgaben (owner, typ, titel, stufe, loesung)
    values (c_lk_a, 'lueckentext', 'Z25b', 1, '{"runden":[{"teile":[{"t":"luecke","id":0,"loesungen":["a"]}]}]}') returning id into v_b;
    insert into public.pakete (owner, titel) values (c_lk_a, 'P-25') returning id into v_p;
    insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values (v_p, v_a, 1), (v_p, v_b, 2);
    insert into public.zuweisungen (owner, paket_id, klasse_id, hausaufgabe_ab, frist, versuche_erlaubt)
    values (c_lk_a, v_p, c_kl_a, now(), now() + interval '12 hours', 2) returning id into v_z; -- früher als P-24: steht oben

    -- 25.1 laufend: Paket oben, mit Frist und 2 übrigen Versuchen je Übung
    set local role anon;
    v := public.schueler_start(t_eule);
    reset role;
    v_pk := v -> 'pakete' -> 0;
    if v_pk ->> 'id' <> v_p::text or (v_pk -> 'hausaufgabe' ->> 'versuche')::int <> 2 or (v_pk -> 'hausaufgabe' ->> 'vorbei')::boolean
       or (v_pk -> 'aufgaben' -> 0 ->> 'versuche_uebrig')::int <> 2 or (v_pk -> 'aufgaben' -> 0 ->> 'gesperrt')::boolean then
      raise exception 'Block 25.1: laufende Hausaufgabe falsch: %', v_pk;
    end if;
    n := n + 1;

    -- 25.2 Tagesregel aus: zweimal am selben Tag, dann verbraucht; die andere Übung hat noch beide Versuche
    for k in 1..2 loop
      v := public.uebung_starten_um(v_s, v_p, v_a, now() + make_interval(mins => k));
      if v ->> 'status' <> 'offen' then raise exception 'Block 25.2: Versuch % nicht gestartet: %', k, v ->> 'status'; end if;
      perform public.runde_pruefen_um(v_s, (v ->> 'durchgang')::uuid, 0, '{"0":"a"}', now() + make_interval(mins => k, secs => 30));
    end loop;
    if public.uebung_starten_um(v_s, v_p, v_a, now() + interval '3 minutes') ->> 'status' <> 'verbraucht' then
      raise exception 'Block 25.2: dritter Versuch erlaubt';
    end if;
    set local role anon;
    v_pk := public.schueler_start(t_eule) -> 'pakete' -> 0;
    reset role;
    if (v_pk -> 'aufgaben' -> 0 ->> 'versuche_uebrig')::int <> 0 or not (v_pk -> 'aufgaben' -> 0 ->> 'gesperrt')::boolean
       or (v_pk -> 'aufgaben' -> 1 ->> 'versuche_uebrig')::int <> 2 or (v_pk -> 'aufgaben' -> 0 ->> 'morgen')::boolean then
      raise exception 'Block 25.2: Stand nach zwei Versuchen falsch: %', v_pk -> 'aufgaben';
    end if;
    n := n + 1;

    -- 25.3 „Versuche neu geben“: ältere Versuche zählen nicht mehr
    insert into public.zuweisung_einzeln (zuweisung_id, schueler_id, owner, neustart_ab) values (v_z, v_s.id, c_lk_a, now() + interval '150 seconds');
    if public.uebung_starten_um(v_s, v_p, v_a, now() + interval '4 minutes') ->> 'status' <> 'offen' then
      raise exception 'Block 25.3: nach Neustart kein Versuch';
    end if;
    n := n + 1;

    -- 25.4 nach der Frist: angefangene Übung läuft weiter, neue nicht; Paket nur sichtbar, solange etwas angefangen ist
    update public.zuweisungen set frist = now() - interval '1 second' where id = v_z;
    if public.uebung_starten_um(v_s, v_p, v_a, now() + interval '5 minutes') ->> 'status' <> 'offen'
       or public.uebung_starten_um(v_s, v_p, v_b, now() + interval '5 minutes') ->> 'status' <> 'vorbei' then
      raise exception 'Block 25.4: Sperre nach der Frist falsch';
    end if;
    set local role anon;
    v_pk := (select x from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ->> 'id' = v_p::text);
    reset role;
    if v_pk is null or not (v_pk -> 'hausaufgabe' ->> 'vorbei')::boolean or (v_pk -> 'aufgaben' -> 0 ->> 'gesperrt')::boolean
       or not (v_pk -> 'aufgaben' -> 1 ->> 'gesperrt')::boolean then
      raise exception 'Block 25.4: Paket mit angefangener Übung falsch: %', v_pk;
    end if;
    delete from public.durchgaenge where schueler_id = v_s.id and aufgabe_id = v_a and fertig_am is null;
    set local role anon;
    if exists (select 1 from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ->> 'id' = v_p::text) then
      raise exception 'Block 25.4: Paket nach der Frist noch sichtbar';
    end if;
    reset role;
    n := n + 1;

    -- 25.5 freigegeben: wieder sichtbar, Tagesregel gilt wieder
    update public.zuweisungen set freigegeben_am = now() where id = v_z;
    if public.uebung_starten_um(v_s, v_p, v_a, now() + interval '6 minutes') ->> 'status' <> 'morgen' then
      raise exception 'Block 25.5: Tagesregel nach Freigabe fehlt';
    end if;
    set local role anon;
    v_pk := (select x from jsonb_array_elements(public.schueler_start(t_eule) -> 'pakete') x where x ->> 'id' = v_p::text);
    reset role;
    if v_pk is null or v_pk -> 'hausaufgabe' <> 'null'::jsonb or not (v_pk -> 'aufgaben' -> 0 ->> 'morgen')::boolean then
      raise exception 'Block 25.5: freigegebenes Paket falsch: %', v_pk;
    end if;
    n := n + 1;

    -- 25.6 neues Kind ohne eigene Frist: keine Hausaufgabe (normale Aufgabe)
    update public.zuweisungen set freigegeben_am = null, frist = now() + interval '1 day' where id = v_z;
    insert into public.schueler (klasse_id, pseudonym, erstellt_am) values (c_kl_a, 'Neu-25', now() + interval '1 second') returning * into v_neu;
    if exists (select 1 from public.hausaufgabe_stand(v_neu, v_p)) or not exists (select 1 from public.hausaufgabe_stand(v_s, v_p)) then
      raise exception 'Block 25.6: neues Kind hat eine Frist';
    end if;
    n := n + 1;
  end;

  -- ---------- 26 Jahreslöschung zum Schuljahresende (Aufgabe 43) ----------
  declare
    v_weg uuid; v_weiter uuid; v_neu uuid; v_kl_weiter uuid; v_aufg uuid;
  begin
    -- 26.1 nur Server und Zeitplan dürfen die Kernfunktionen aufrufen, anon nicht einmal den Knopf
    set local role anon;
    begin
      perform public.jahresloeschung();
      raise exception 'Block 26.1: anon darf jahresloeschung aufrufen';
    exception when insufficient_privilege then null;
    end;
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin
      perform public.jahresloeschung_fuer(c_lk_b, 2027::smallint, false);
      raise exception 'Block 26.1: Lehrkraft darf jahresloeschung_fuer aufrufen';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.jahresloeschung_automatisch('2027-09-01');
      raise exception 'Block 26.1: Lehrkraft darf jahresloeschung_automatisch aufrufen';
    exception when insufficient_privilege then null;
    end;
    reset role;
    n := n + 1;

    -- Testdaten: Klasse A (wird geleert), Klasse „weiter“ (wird weitergeführt), ein Kind von nach dem 1. August
    insert into public.klassen (owner, name, kerncurriculum, weiter_im_jahr) values (c_lk_a, 'Test weiter', 'Realschule', 2027)
      returning id into v_kl_weiter;
    insert into public.schueler (owner, klasse_id, pseudonym) values (c_lk_a, c_kl_a, 'Weg-26') returning id into v_weg;
    insert into public.schueler (owner, klasse_id, pseudonym) values (c_lk_a, v_kl_weiter, 'Weiter-26') returning id into v_weiter;
    insert into public.schueler (owner, klasse_id, pseudonym, erstellt_am) values (c_lk_a, c_kl_a, 'Neu-26', '2027-08-05 10:00+02')
      returning id into v_neu;
    v_aufg := (select id from public.aufgaben where owner = c_lk_a limit 1);
    if v_aufg is null then raise exception 'Block 26.2: Testaufgabe von Lehrkraft A fehlt'; end if;
    insert into public.loesung_angesehen (schueler_id, aufgabe_id) values (v_weg, v_aufg), (v_weiter, v_aufg);
    insert into public.muenz_ereignisse (schueler_id, grund, schluessel, muenzen) values
      (v_weg, 'lehrkraft', 'test-26', 10), (v_weiter, 'lehrkraft', 'test-26', 10);
    update public.einstellungen set loeschung_jahr = 2026 where owner in (c_lk_a, c_lk_b);

    -- 26.2 Löschung 2027 für Lehrkraft A
    if public.jahresloeschung_fuer(c_lk_a, 2027::smallint, false) < 3 then
      raise exception 'Block 26.2: zu wenige Schüler:innen gelöscht';
    end if;
    if exists (select 1 from public.schueler where id = v_weg) or exists (select 1 from public.muenz_ereignisse where schueler_id = v_weg)
       or exists (select 1 from public.schueler where owner = c_lk_a and klasse_id = c_kl_a and id <> v_neu) then
      raise exception 'Block 26.2: Kind aus nicht weitergeführter Klasse nicht ganz gelöscht';
    end if;
    if not exists (select 1 from public.schueler where id = v_neu) then
      raise exception 'Block 26.2: Kind von nach dem 1. August wurde gelöscht';
    end if;
    if not exists (select 1 from public.schueler where id = v_weiter)
       or not exists (select 1 from public.muenz_ereignisse where schueler_id = v_weiter)
       or exists (select 1 from public.loesung_angesehen where schueler_id = v_weiter) then
      raise exception 'Block 26.2: weitergeführte Klasse falsch (Kind und Münzen bleiben, Ergebnisse weg)';
    end if;
    if not exists (select 1 from public.klassen where id = c_kl_a) or not exists (select 1 from public.aufgaben where id = v_aufg)
       or (select loeschung_jahr from public.einstellungen where owner = c_lk_a) <> 2027
       or (select count(*) from public.schueler where owner = c_lk_b) = 0 then
      raise exception 'Block 26.2: Klasse, Übung, Vermerk oder Daten von Lehrkraft B falsch';
    end if;
    n := n + 1;

    -- 26.3 automatisch: im August nichts, ab 1. September nur, wer noch nicht gelöscht hat (hier B, nicht A)
    if public.jahresloeschung_automatisch('2027-08-31') <> 0 then
      raise exception 'Block 26.3: automatische Löschung schon im August';
    end if;
    perform public.jahresloeschung_automatisch('2027-09-01');
    if exists (select 1 from public.schueler where owner = c_lk_b)
       or not (select loeschung_automatisch from public.einstellungen where owner = c_lk_b)
       or (select loeschung_automatisch from public.einstellungen where owner = c_lk_a)
       or not exists (select 1 from public.schueler where id = v_neu) then
      raise exception 'Block 26.3: automatische Löschung falsch';
    end if;
    n := n + 1;
  end;

  -- ---------- 27 Ordner für Übungen, Erklärungen, Pakete ----------
  declare
    v_ordner uuid; v_aufg uuid; v_zeit timestamptz; v_paket_b uuid;
  begin
    v_aufg := (select id from public.aufgaben where owner = c_lk_a limit 1);
    -- alte Änderungszeit setzen, ohne dass Trigger sie überschreiben
    set local session_replication_role = replica;
    update public.aufgaben set geaendert_am = '2020-01-01' where id = v_aufg;
    set local session_replication_role = origin;
    insert into public.pakete (owner, titel) values (c_lk_b, 'P-27') returning id into v_paket_b;

    -- 27.1 Lehrkraft A legt einen Ordner an und verschiebt: geaendert_am bleibt (Durchgänge der Kinder laufen weiter)
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    insert into public.ordner (liste, name) values ('uebungen', 'Test-Ordner') returning id into v_ordner;
    update public.aufgaben set ordner_id = v_ordner where id = v_aufg;
    select geaendert_am into v_zeit from public.aufgaben where id = v_aufg;
    if v_zeit <> '2020-01-01' or (select ordner_id from public.aufgaben where id = v_aufg) is distinct from v_ordner then
      raise exception 'Block 27.1: Verschieben ändert geaendert_am oder klappt nicht';
    end if;
    update public.aufgaben set titel = titel || ' x' where id = v_aufg;
    if (select geaendert_am from public.aufgaben where id = v_aufg) = '2020-01-01' then
      raise exception 'Block 27.1: echte Änderung setzt geaendert_am nicht mehr';
    end if;
    reset role;
    n := n + 1;

    -- 27.2 Lehrkraft B sieht den Ordner nicht und kann ihn nicht benutzen
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if exists (select 1 from public.ordner where id = v_ordner) then
      raise exception 'Block 27.2: Lehrkraft B sieht Ordner von A';
    end if;
    begin
      update public.pakete set ordner_id = v_ordner where id = v_paket_b;
      raise exception 'Block 27.2: Lehrkraft B kann fremden Ordner benutzen';
    exception when foreign_key_violation then null;
    end;
    reset role;
    set local role anon;
    begin
      perform 1 from public.ordner;
      raise exception 'Block 27.2: anon kann ordner lesen';
    exception when insufficient_privilege then null;
    end;
    reset role;
    n := n + 1;

    -- 27.3 Ordner löschen: die Übung bleibt, nur ohne Ordner
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    delete from public.ordner where id = v_ordner;
    reset role;
    if not exists (select 1 from public.aufgaben where id = v_aufg and ordner_id is null) then
      raise exception 'Block 27.3: Übung nach Löschen des Ordners weg oder noch im Ordner';
    end if;
    n := n + 1;
  end;

  -- ---------- 28 Einheiten und Reihenfolge je Klasse ----------
  declare
    v_token text; v_p1 uuid; v_p2 uuid; v_p3 uuid; v_einheit uuid; v_titel text[]; v_start jsonb;
  begin
    insert into public.schueler (owner, klasse_id, pseudonym) values (c_lk_a, c_kl_a, 'Ordnung-28') returning token into v_token;
    insert into public.pakete (owner, titel) values (c_lk_a, 'R-neu') returning id into v_p1;
    insert into public.pakete (owner, titel) values (c_lk_a, 'R-einheit') returning id into v_p2;
    insert into public.pakete (owner, titel) values (c_lk_a, 'R-lose') returning id into v_p3;
    insert into public.zuweisungen (owner, paket_id, klasse_id, erstellt_am) values
      (c_lk_a, v_p2, c_kl_a, now() - interval '3 days'), (c_lk_a, v_p3, c_kl_a, now() - interval '2 days'), (c_lk_a, v_p1, c_kl_a, now() - interval '1 day');

    -- 28.1 Lehrkraft A legt eine Einheit an und ordnet; Lehrkraft B kommt an nichts davon heran
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    insert into public.einheiten (klasse_id, name) values (c_kl_a, 'Klassenarbeit') returning id into v_einheit;
    insert into public.klassen_reihenfolge (klasse_id, paket_id, einheit_id, position) values (c_kl_a, v_p2, v_einheit, 0), (c_kl_a, v_p3, null, 0);
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', c_lk_b, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if exists (select 1 from public.einheiten where id = v_einheit) or exists (select 1 from public.klassen_reihenfolge where klasse_id = c_kl_a) then
      raise exception 'Block 28.1: Lehrkraft B sieht Einheiten oder Reihenfolge von A';
    end if;
    begin
      insert into public.einheiten (klasse_id, name) values (c_kl_a, 'fremd');
      raise exception 'Block 28.1: Lehrkraft B legt Einheit in fremder Klasse an';
    exception when insufficient_privilege then null;
    end;
    begin
      insert into public.klassen_reihenfolge (klasse_id, paket_id) values (c_kl_b, v_p1);
      raise exception 'Block 28.1: Lehrkraft B ordnet fremdes Paket';
    exception when insufficient_privilege then null;
    end;
    reset role;
    set local role anon;
    begin
      perform 1 from public.einheiten;
      raise exception 'Block 28.1: anon kann einheiten lesen';
    exception when insufficient_privilege then null;
    end;
    reset role;
    n := n + 1;

    -- 28.2 Kind sieht: neu Zugeteiltes ohne Platz zuerst, dann sortiert ohne Einheit, dann die Einheit (mit Namen)
    v_start := public.schueler_start(v_token);
    select array_agg(p ->> 'titel' order by i) into v_titel
    from jsonb_array_elements(v_start -> 'pakete') with ordinality x (p, i) where p ->> 'titel' like 'R-%';
    if v_titel <> array['R-neu', 'R-lose', 'R-einheit'] then
      raise exception 'Block 28.2: falsche Reihenfolge %', v_titel;
    end if;
    if (select p -> 'einheit' ->> 'name' from jsonb_array_elements(v_start -> 'pakete') p where p ->> 'titel' = 'R-einheit') is distinct from 'Klassenarbeit'
       or (select p -> 'einheit' from jsonb_array_elements(v_start -> 'pakete') p where p ->> 'titel' = 'R-lose') <> 'null'::jsonb then
      raise exception 'Block 28.2: Einheit fehlt oder steht am falschen Paket';
    end if;
    n := n + 1;

    -- 28.3 Einheit löschen: Paket bleibt zugeteilt und geordnet, nur ohne Einheit
    delete from public.einheiten where id = v_einheit;
    if not exists (select 1 from public.klassen_reihenfolge where paket_id = v_p2 and einheit_id is null)
       or not exists (select 1 from public.zuweisungen where paket_id = v_p2 and entfernt_am is null) then
      raise exception 'Block 28.3: Löschen der Einheit nimmt das Paket mit';
    end if;
    n := n + 1;
  end;

  raise exception 'ALLE TESTS BESTANDEN (%)', n;
end
$test$;
