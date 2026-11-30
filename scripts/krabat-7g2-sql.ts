// Krabat-Satzbau für die Klasse 7G2 (Jazz 2026-11-30), Inhalte: inhalte/krabat-7g2.ts. Vorbild: scripts/reihe7-sql.ts.
// Jede Runde wird mit den Prüfregeln des Editors gelesen; danach wird jede richtige Reihenfolge so geprüft, wie es die
// Datenbank tut (baustein_norm je Platz). Ein Fehler bricht ab.
// Aufruf: node scripts/krabat-7g2-sql.ts <anlegen.sql> <zuteilen.sql>
//   anlegen.sql:  4 Übungen + 1 Paket (Jg. 7, Gymnasium), noch keiner Klasse zugeteilt (Schüler:innen sehen nichts)
//   zuteilen.sql: Paket der Klasse 7G2 zuteilen (erst nach Freigabe durch Jazz)
// Einspielen: npx supabase db query --linked -f <datei>
// Wiederholbar: feste ids (md5 aus einem Schlüssel); vorhandene Übungen werden aktualisiert, Versuche bleiben erhalten.
import { createHash } from 'node:crypto'
import { writeFileSync } from 'node:fs'
import { bausteinNorm, reihenZuTeilen } from '../src/lib/lueckentext.ts'
import type { ReiheTeil } from '../src/lib/typen.ts'
import { ANWEISUNG, KLASSE, PAKET_TITEL, UEBUNGEN } from '../inhalte/krabat-7g2.ts'

const uuid = (schluessel: string) => {
  const h = createHash('md5').update(`krabat7g2:${schluessel}`).digest('hex')
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-a${h.slice(17, 20)}-${h.slice(20, 32)}`
}
let saat = 72
const zufall = () => ((saat = (saat * 16807) % 2147483647) - 1) / 2147483646
const sql = (s: string) => `'${s.replace(/'/g, "''")}'`
const json = (v: unknown) => `${sql(JSON.stringify(v))}::jsonb`
// genau eine Klasse 7G2, sonst Abbruch
const KLASSE_SQL = `(select id from public.klassen where name = ${sql(KLASSE)})`
const OWNER = `(select owner from public.klassen where name = ${sql(KLASSE)})`

/** Satz „Wort Wort , Wort.“ → Zeile mit Kärtchen „Wort | Wort | , | Wort.“ */
const zeile = (satz: string) => satz.trim().split(/\s+/).join(' | ')

/** Wie die Datenbank prüft: Kennungen der gelegten Reihe → Text je Platz, gegen jede Lösung vergleichen */
function pruefe(teil: ReiheTeil, satz: string, wo: string) {
  const woerter = satz.replace(/[.?!]+$/, '').split(/\s+/)
  const frei = [...teil.bausteine]
  const gelegt = woerter.map((w) => {
    const i = frei.findIndex((b) => bausteinNorm(b.v) === bausteinNorm(w))
    if (i < 0) throw new Error(`${wo}: Kärtchen „${w}“ fehlt`)
    return frei.splice(i, 1)[0].k
  })
  const text = (k: string) => teil.bausteine.find((b) => b.k === k)!.v
  const richtig = teil.loesungen.some((l) => l.length === gelegt.length && l.every((v, i) => bausteinNorm(v) === bausteinNorm(text(gelegt[i]))))
  if (!richtig) throw new Error(`${wo}: „${satz}“ wird nicht als richtig erkannt`)
  // gemischt (nach Kennung sortiert, wie die Schüler:innen es sehen) darf es nicht schon richtig sein
  const gemischt = [...teil.bausteine].sort((a, b) => a.k.localeCompare(b.k)).map((b) => bausteinNorm(b.v)).join(' ')
  if (teil.loesungen.some((l) => l.map(bausteinNorm).join(' ') === gemischt)) throw new Error(`${wo}: gemischt schon richtig`)
}

const aus: string[] = ['-- erzeugt von scripts/krabat-7g2-sql.ts, nicht von Hand ändern', 'begin;']
aus.push(
  `do $$ begin if (select count(*) from public.klassen where name = ${sql(KLASSE)}) <> 1 then raise exception 'Klasse ${KLASSE} nicht genau einmal gefunden'; end if; end $$;`,
)
const ids: string[] = []
let runden = 0
for (const u of UEBUNGEN) {
  const id = uuid(`uebung:${u.kurz}`)
  ids.push(id)
  const rundenLoesung = u.saetze.map((s, i) => {
    const wo = `${u.titel}, Satz ${i + 1}`
    const text = [s.satz, ...(s.auch ?? [])].map(zeile).join('\n')
    const { teile, fehler } = reihenZuTeilen(text, zufall)
    if (fehler.length) throw new Error(`${wo}: ${fehler.join(' ')}\n${text}`)
    const teil = teile[0] as ReiheTeil
    for (const l of [s.satz, ...(s.auch ?? [])]) pruefe(teil, l, wo)
    runden++
    return { text, gross_klein_beachten: true, darstellung: 'antippen', kategorien: [], teile }
  })
  aus.push(
    `insert into public.aufgaben (id, owner, typ, titel, anweisung, hinweis, stufe, loesung, monster, runden_je_durchgang, spiel) values ('${id}', ${OWNER}, 'reihenfolge', ${sql(u.titel)}, ${sql(ANWEISUNG)}, ${sql(u.hinweis)}, ${u.stufe}, ${json({ runden: rundenLoesung })}, ${sql(u.monster)}, ${rundenLoesung.length}, ${json({ reihenfolge: true })})` +
      ` on conflict (id) do update set typ = excluded.typ, titel = excluded.titel, anweisung = excluded.anweisung, hinweis = excluded.hinweis, stufe = excluded.stufe, loesung = excluded.loesung, monster = excluded.monster, runden_je_durchgang = excluded.runden_je_durchgang, spiel = excluded.spiel, archiviert = false;`,
  )
  aus.push(`delete from public.aufgabe_kompetenzen where aufgabe_id = '${id}';`)
  aus.push(
    `insert into public.aufgabe_kompetenzen (aufgabe_id, kompetenz_id) select '${id}', k.id from public.kompetenzen k where k.kerncurriculum = 'Gymnasium' and k.kurzname in (${u.kompetenzen.map(sql).join(', ')});`,
  )
}
const paketId = uuid('paket')
aus.push(
  `insert into public.pakete (id, owner, titel, jahrgaenge, zweige) values ('${paketId}', ${OWNER}, ${sql(PAKET_TITEL)}, '{7}', '{Gymnasium}') on conflict (id) do update set titel = excluded.titel, archiviert = false;`,
)
aus.push(`delete from public.paket_aufgaben where paket_id = '${paketId}';`)
aus.push(`insert into public.paket_aufgaben (paket_id, aufgabe_id, position) values ${ids.map((a, i) => `('${paketId}', '${a}', ${i})`).join(', ')};`)
aus.push('commit;')
aus.push(
  `select a.titel, a.stufe, jsonb_array_length(a.loesung -> 'runden') as runden, jsonb_array_length(a.inhalt -> 'runden') as schueler_runden, (select count(*) from public.aufgabe_kompetenzen ak where ak.aufgabe_id = a.id) as kompetenzen from public.paket_aufgaben pa join public.aufgaben a on a.id = pa.aufgabe_id where pa.paket_id = '${paketId}' order by pa.position;`,
)

const zuteilen = [
  '-- erzeugt von scripts/krabat-7g2-sql.ts: Paket der Klasse 7G2 zuteilen (wie „Zuteilen“ auf der Klassenseite)',
  'begin;',
  `insert into public.zuweisungen (owner, paket_id, klasse_id) select ${OWNER}, '${paketId}', ${KLASSE_SQL} where not exists (select 1 from public.zuweisungen z where z.paket_id = '${paketId}' and z.klasse_id = ${KLASSE_SQL} and z.entfernt_am is null);`,
  'commit;',
  `select k.name, p.titel, z.erstellt_am from public.zuweisungen z join public.klassen k on k.id = z.klasse_id join public.pakete p on p.id = z.paket_id where z.paket_id = '${paketId}' and z.entfernt_am is null;`,
]

const [ziel, zielZuteilen] = process.argv.slice(2)
if (!ziel || !zielZuteilen) throw new Error('Bitte zwei Ausgabedateien angeben.')
writeFileSync(ziel, aus.join('\n') + '\n')
writeFileSync(zielZuteilen, zuteilen.join('\n') + '\n')
console.log(`${UEBUNGEN.length} Übungen, ${runden} Sätze, Paket ${paketId} → ${ziel}, ${zielZuteilen}`)
