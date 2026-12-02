// Klassen-Aufgaben Teilaufgabe 2 (Jazz 2026-11-18, Konzept docs/umbau/konzept-klassen-aufgaben.md):
// Reiter „Aufgaben“ der Klassenseite. Zugeteilt werden nur fertige Pakete (in der Oberfläche heißt ein zugeteiltes Paket „Aufgabe“).
// Herausnehmen blendet nur aus (Funktion herausnehmen), Ergebnisse bleiben. Zuteilen über die Funktion zuteilen.
import { useCallback, useEffect, useState } from 'react'
import { fehlerText } from '../lib/fehler'
import { LEERER_FILTER, passt } from '../lib/filter'
import { supabase } from '../lib/supabase'
import type { Klasse, Paket } from '../lib/typen'
import { ListenFilter, useGemerkt, useKompetenzen } from './ListenFilter'
import { PaketTags } from './PaketTags'
import { imOrdner, OrdnerFilter } from './Ordner'
import { KlassenHausaufgaben } from './Hausaufgaben'
import { fristText } from '../lib/frist'
import { closestCenter, DndContext, KeyboardSensor, MouseSensor, TouchSensor, useSensor, useSensors } from '@dnd-kit/core'
import { arrayMove, SortableContext, sortableKeyboardCoordinates, useSortable, verticalListSortingStrategy } from '@dnd-kit/sortable'
import { CSS } from '@dnd-kit/utilities'

type Kind = { id: string; pseudonym: string }
type PaketZeile = Paket & { paket_aufgaben: { aufgaben: { aufgabe_kompetenzen: { kompetenz_id: string }[] } | null }[] }
type Zuteilung = {
  id: string
  paket_id: string
  klasse_id: string | null
  schueler_id: string | null
  erstellt_am: string
  hausaufgabe_ab: string | null
  frist: string | null
  freigegeben_am: string | null
  zuweisung_einzeln: { schueler_id: string; entfernt_am: string | null; frist: string | null; freigegeben_am: string | null }[]
}

// Einheiten und Reihenfolge je Klasse (Jazz 2026-12-02, Migration einheiten)
type Einheit = { id: string; name: string; position: number; erstellt_am: string }
type Platz = { paket_id: string; einheit_id: string | null; position: number }

const SORTIERUNGEN = [
  { wert: 'neu', name: 'neueste zuerst' },
  { wert: 'titel', name: 'Titel (A bis Z)' },
]

const datum = (iso: string) => new Intl.DateTimeFormat('de-DE', { timeZone: 'Europe/Berlin', day: '2-digit', month: '2-digit' }).format(new Date(iso))
const namen = (ids: string[], kinder: Kind[]) =>
  kinder
    .filter((k) => ids.includes(k.id))
    .map((k) => k.pseudonym)
    .join(', ')

export function KlassenAufgaben({ klasse, schueler, ansicht }: { klasse: Klasse; schueler: Kind[]; ansicht: 'aufgaben' | 'hausaufgaben' }) {
  const [pakete, setPakete] = useState<PaketZeile[] | null>(null)
  const [zuteilungen, setZuteilungen] = useState<Zuteilung[]>([])
  const [fehler, setFehler] = useState<string | null>(null)
  const [meldung, setMeldung] = useState<string | null>(null)
  const [filter, setFilter] = useGemerkt('klasse-pakete-filter', LEERER_FILTER)
  const [sortWert, setSortWert] = useGemerkt('klasse-pakete-sortierung', 'neu')
  const [gewaehlt, setGewaehlt] = useState<string[]>([])
  const [dialog, setDialog] = useState(false)
  const [einheiten, setEinheiten] = useState<Einheit[]>([])
  const [plaetze, setPlaetze] = useState<Platz[]>([])
  const sensoren = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 8 } }),
    useSensor(TouchSensor, { activationConstraint: { distance: 8 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )
  const kompetenzen = useKompetenzen(setFehler)
  const schluessel = schueler.map((s) => s.id).join(',')

  const laden = useCallback(async () => {
    const wer = schluessel ? `klasse_id.eq.${klasse.id},schueler_id.in.(${schluessel})` : `klasse_id.eq.${klasse.id}`
    const [p, z, e, r] = await Promise.all([
      supabase
        .from('pakete')
        .select('*, paket_aufgaben(aufgaben(aufgabe_kompetenzen(kompetenz_id)))')
        .eq('archiviert', false)
        .order('erstellt_am', { ascending: false }),
      supabase
        .from('zuweisungen')
        .select('id, paket_id, klasse_id, schueler_id, erstellt_am, hausaufgabe_ab, frist, freigegeben_am, zuweisung_einzeln(schueler_id, entfernt_am, frist, freigegeben_am)')
        .is('entfernt_am', null)
        .or(wer),
      supabase.from('einheiten').select('id, name, position, erstellt_am').eq('klasse_id', klasse.id).order('position').order('erstellt_am'),
      supabase.from('klassen_reihenfolge').select('paket_id, einheit_id, position').eq('klasse_id', klasse.id),
    ])
    const fehlerhaft = [p, z, e, r].find((x) => x.error)
    if (fehlerhaft?.error) return setFehler(fehlerText(fehlerhaft.error))
    setEinheiten(e.data as Einheit[])
    setPlaetze(r.data as Platz[])
    setPakete(p.data as PaketZeile[])
    setZuteilungen(z.data as Zuteilung[])
  }, [klasse.id, schluessel])

  useEffect(() => {
    // auch beim Zurückschalten aus „Hausaufgaben“, dort kann sich etwas geändert haben
    void laden()
  }, [laden, ansicht])

  // Je Paket: wer hat es gerade? (Klassen-Zuteilung ohne Herausgenommene, dazu Einzel-Zuteilungen)
  const zugeteilt = (pakete ?? []).flatMap((p) => {
    const eigene = zuteilungen.filter((z) => z.paket_id === p.id)
    if (eigene.length === 0) return []
    const ganz = eigene.find((z) => z.klasse_id)
    const raus = new Set(ganz?.zuweisung_einzeln.filter((e) => e.entfernt_am).map((e) => e.schueler_id) ?? [])
    const einzeln = new Set(eigene.flatMap((z) => (z.schueler_id ? [z.schueler_id] : [])))
    const haben = schueler.filter((s) => (ganz && !raus.has(s.id)) || einzeln.has(s.id)).map((s) => s.id)
    const zeiten = eigene.map((z) => z.erstellt_am).sort()
    const seit = zeiten[0]
    const neuste = zeiten[zeiten.length - 1]
    // laufende Hausaufgabe (Einzelheiten in der Ansicht Hausaufgaben)
    const ha = eigene.find((z) => z.hausaufgabe_ab && !z.freigegeben_am && z.frist && Date.parse(z.frist) > Date.now())
    // Klassenfrist vorbei, aber einzelne haben noch eine eigene Frist
    const einzelne = !ha && eigene.some((z) => z.hausaufgabe_ab && !z.freigegeben_am && z.zuweisung_einzeln.some((e) => !e.entfernt_am && !e.freigegeben_am && e.frist && Date.parse(e.frist) > Date.now()))
    return [{ paket: p, ganz: !!ganz, haben, seit, neuste, bis: ha?.frist ?? null, einzelne }]
  })
  const schonZugeteilt = new Set(zugeteilt.map((z) => z.paket.id))

  const ids = (p: PaketZeile) => [...new Set(p.paket_aufgaben.flatMap((pa) => pa.aufgaben?.aufgabe_kompetenzen.map((z) => z.kompetenz_id) ?? []))]
  const [ordnerWahl, setOrdnerWahl] = useGemerkt('klasse-pakete-ordner', '')
  const gefiltert = pakete?.filter((p) => passt(p.titel, ids(p), filter, kompetenzen, p.zweige) && imOrdner(ordnerWahl, p.ordner_id))
  const sortiert = sortWert === 'titel' ? gefiltert && [...gefiltert].sort((a, b) => a.titel.localeCompare(b.titel, 'de', { numeric: true })) : gefiltert
  const verwendet = [...new Set((pakete ?? []).flatMap(ids))].flatMap((id) => kompetenzen.get(id) ?? [])

  async function herausnehmen(paket: Paket, kinder: string[] | null) {
    const { error } = await supabase.rpc('herausnehmen', { p_paket: paket.id, p_klasse: klasse.id, p_schueler: kinder })
    if (error) return setFehler(fehlerText(error))
    // für alle heraus: Platz vergessen, damit es beim erneuten Zuteilen wieder oben als neu erscheint
    if (!kinder) await supabase.from('klassen_reihenfolge').delete().eq('klasse_id', klasse.id).eq('paket_id', paket.id)
    setFehler(null)
    setMeldung(kinder ? `„${paket.titel}“ für ${namen(kinder, schueler)} herausgenommen. Die Ergebnisse bleiben erhalten.` : `„${paket.titel}“ für die ganze Klasse herausgenommen. Die Ergebnisse bleiben erhalten.`)
    void laden()
  }

  // Reihenfolge wie bei den Kindern: noch nie Sortiertes (neu Zugeteiltes) zuerst, dann nach Platz
  const platz = new Map(plaetze.map((x) => [x.paket_id, x]))
  const gruppe = (einheitId: string | null) =>
    zugeteilt
      .filter((z) => (platz.get(z.paket.id)?.einheit_id ?? null) === einheitId)
      .sort((a, b) => {
        const pa = platz.get(a.paket.id)
        const pb = platz.get(b.paket.id)
        if (!pa !== !pb) return pa ? 1 : -1
        return (pa && pb ? pa.position - pb.position : 0) || b.neuste.localeCompare(a.neuste)
      })

  async function speichern(auftrag: PromiseLike<{ error: unknown }>) {
    const { error } = await auftrag
    if (error) setFehler(fehlerText(error))
    else setFehler(null)
    void laden()
  }

  /** Pakete einer Gruppe in dieser Reihenfolge speichern (verschiebt sie dabei auch in die Einheit) */
  function ordnen(einheitId: string | null, reihe: string[]) {
    const neu = reihe.map((paket_id, i) => ({ klasse_id: klasse.id, paket_id, einheit_id: einheitId, position: i }))
    setPlaetze((alt) => [...alt.filter((x) => !reihe.includes(x.paket_id)), ...neu]) // sofort zeigen
    void speichern(supabase.from('klassen_reihenfolge').upsert(neu))
  }
  const inEinheit = (paketId: string, einheitId: string | null) => ordnen(einheitId, [...gruppe(einheitId).map((z) => z.paket.id), paketId])

  function einheitNeu() {
    const name = window.prompt('Name der Einheit (z. B. Vorbereitung Klassenarbeit):')?.trim()
    if (name) void speichern(supabase.from('einheiten').insert({ klasse_id: klasse.id, name: name.slice(0, 60), position: einheiten.length }))
  }
  function einheitenOrdnen(reihe: Einheit[]) {
    setEinheiten(reihe)
    void speichern(supabase.from('einheiten').upsert(reihe.map((e, i) => ({ id: e.id, klasse_id: klasse.id, name: e.name, position: i }))))
  }
  async function einheitHerausnehmen(e: Einheit) {
    const liste = gruppe(e.id)
    if (!window.confirm(`Alle ${liste.length} Pakete der Einheit „${e.name}“ für die ganze Klasse herausnehmen?\n\nDie Ergebnisse bleiben erhalten.`)) return
    for (const z of liste) {
      const { error } = await supabase.rpc('herausnehmen', { p_paket: z.paket.id, p_klasse: klasse.id, p_schueler: null })
      if (error) return setFehler(fehlerText(error))
    }
    setMeldung(`Einheit „${e.name}“ herausgenommen. Die Ergebnisse bleiben erhalten.`)
    void laden()
  }

  /** Eine Gruppe (ohne Einheit oder eine Einheit): ziehen oder ↑ ↓, Einheit wählen */
  const gruppeZeigen = (einheitId: string | null) => {
    const liste = gruppe(einheitId)
    const reihe = liste.map((z) => z.paket.id)
    if (liste.length === 0) return <p className="lk-leise">{einheitId ? 'Noch leer. Wählen Sie bei einem Paket diese Einheit aus.' : 'Alle Pakete liegen in Einheiten.'}</p>
    return (
      <DndContext
        sensors={sensoren}
        collisionDetection={closestCenter}
        onDragEnd={(e) => {
          const von = reihe.indexOf(String(e.active.id))
          const nach = reihe.indexOf(String(e.over?.id))
          if (von >= 0 && nach >= 0 && von !== nach) ordnen(einheitId, arrayMove(reihe, von, nach))
        }}
      >
        <SortableContext items={reihe} strategy={verticalListSortingStrategy}>
          <ul className="lk-liste">
            {liste.map((z, i) => (
              <ZugeteiltZeile
                key={z.paket.id}
                {...z}
                schueler={schueler}
                herausnehmen={(kinder) => void herausnehmen(z.paket, kinder)}
                erste={i === 0}
                letzte={i === liste.length - 1}
                hoch={() => ordnen(einheitId, arrayMove(reihe, i, i - 1))}
                runter={() => ordnen(einheitId, arrayMove(reihe, i, i + 1))}
                einheiten={einheiten}
                einheitId={einheitId}
                onEinheit={(ziel) => inEinheit(z.paket.id, ziel)}
              />
            ))}
          </ul>
        </SortableContext>
      </DndContext>
    )
  }

  return (
    <>
      {fehler && <p className="lk-hinweis" role="alert">{fehler}</p>}
      {meldung && <p className="lk-erfolg" role="status">{meldung}</p>}

      {ansicht === 'hausaufgaben' ? (
        <KlassenHausaufgaben klasse={klasse} />
      ) : (
        <>
          <section className="lk-abschnitt">
            <h2>Zugeteilt an diese Klasse</h2>
            {pakete === null ? (
              <p className="lk-leise" role="status">Lädt …</p>
            ) : (
              <>
                {zugeteilt.length === 0 ? (
                  <p>Noch keine Aufgaben. Wählen Sie unten Pakete aus und tippen Sie auf „Zuteilen“.</p>
                ) : (
                <p className="lk-leise">
                  In dieser Reihenfolge sehen die Kinder ihre Aufgaben. Ziehen Sie am Griff ⠿ oder nutzen Sie ↑ ↓. Laufende Hausaufgaben stehen bei den Kindern
                  immer ganz oben.
                </p>
                )}
                {einheiten.length > 0 && zugeteilt.length > 0 && <h3>Ohne Einheit</h3>}
                {zugeteilt.length > 0 && gruppeZeigen(null)}
                {einheiten.map((e, i) => (
                  <div key={e.id} className="lk-einheit">
                    <div className="lk-einheit__kopf">
                      <EinheitName name={e.name} umbenennen={(name) => void speichern(supabase.from('einheiten').update({ name }).eq('id', e.id))} />
                      <div className="lk-knopfreihe">
                        <button type="button" className="lk-knopf" disabled={i === 0} onClick={() => einheitenOrdnen(arrayMove(einheiten, i, i - 1))} aria-label={`Einheit ${e.name} nach oben`}>
                          ↑
                        </button>
                        <button type="button" className="lk-knopf" disabled={i === einheiten.length - 1} onClick={() => einheitenOrdnen(arrayMove(einheiten, i, i + 1))} aria-label={`Einheit ${e.name} nach unten`}>
                          ↓
                        </button>
                        <details className="lk-mehr">
                          <summary className="lk-knopf" aria-label={`Weitere Aktionen für Einheit ${e.name}`}>
                            ⋯ Mehr
                          </summary>
                          <div className="lk-mehr__liste">
                            <button type="button" className="lk-knopf" disabled={gruppe(e.id).length === 0} onClick={() => void einheitHerausnehmen(e)}>
                              Alle herausnehmen
                            </button>
                            <button
                              type="button"
                              className="lk-knopf"
                              onClick={() => {
                                if (window.confirm(`Einheit „${e.name}“ löschen?\n\nDie Pakete darin bleiben zugeteilt und stehen danach ohne Einheit.`))
                                  void speichern(supabase.from('einheiten').delete().eq('id', e.id))
                              }}
                            >
                              Einheit löschen
                            </button>
                          </div>
                        </details>
                      </div>
                    </div>
                    {gruppeZeigen(e.id)}
                  </div>
                ))}
              </>
            )}
            {pakete !== null && (
              <div className="lk-knopfreihe">
                <button type="button" className="lk-knopf" onClick={einheitNeu}>
                  + Neue Einheit
                </button>
              </div>
            )}
          </section>

          <section className="lk-abschnitt">
            <h2>Pakete</h2>
            <p className="lk-leise">Haken Sie Pakete an und tippen Sie auf „Zuteilen“. Archivierte Pakete stehen nicht in der Liste.</p>
            {pakete && pakete.length > 0 && (
              <>
                <ListenFilter filter={filter} onChange={setFilter} verwendet={verwendet} treffer={gefiltert?.length ?? 0} gesamt={pakete.length} suchText="Paketname …" />
                <div className="lk-zeile">
                  <OrdnerFilter liste="pakete" wert={ordnerWahl} onChange={setOrdnerWahl} />
                  <label>
                    Sortieren
                    <select className="lk-feld" value={sortWert} onChange={(e) => setSortWert(e.target.value)}>
                      {SORTIERUNGEN.map((s) => (
                        <option key={s.wert} value={s.wert}>
                          {s.name}
                        </option>
                      ))}
                    </select>
                  </label>
                  <button type="button" className="lk-knopf lk-knopf--haupt" disabled={gewaehlt.length === 0} onClick={() => setDialog(true)}>
                    Zuteilen{gewaehlt.length > 0 && ` (${gewaehlt.length})`}
                  </button>
                </div>
              </>
            )}
            {sortiert === undefined ? null : pakete?.length === 0 ? (
              <p>Noch keine Pakete. Legen Sie unter „Pakete“ das erste an.</p>
            ) : sortiert.length === 0 ? (
              <p>Kein Paket passt zu diesem Filter.</p>
            ) : (
              <ul className="lk-liste">
                {sortiert.map((p) => (
                  <li key={p.id}>
                    <label className="lk-eintrag lk-wahlzeile">
                      <input
                        type="checkbox"
                        checked={gewaehlt.includes(p.id)}
                        onChange={() => setGewaehlt((alt) => (alt.includes(p.id) ? alt.filter((x) => x !== p.id) : [...alt, p.id]))}
                      />
                      <span className="lk-wahltext">
                        <strong>{p.titel}</strong>
                        <span className="lk-leise">
                          {p.paket_aufgaben.length} Übungen{schonZugeteilt.has(p.id) && ' · schon zugeteilt'}
                        </span>
                        <PaketTags jahrgaenge={p.jahrgaenge} zweige={p.zweige} />
                      </span>
                    </label>
                  </li>
                ))}
              </ul>
            )}
          </section>
        </>
      )}

      {dialog && pakete && (
        <ZuteilenDialog
          pakete={pakete.filter((p) => gewaehlt.includes(p.id))}
          klasseId={klasse.id}
          onSchliessen={() => setDialog(false)}
          onFertig={(text) => {
            setDialog(false)
            setGewaehlt([])
            setFehler(null)
            setMeldung(text)
            void laden()
          }}
        />
      )}
    </>
  )
}

/** Name einer Einheit; ✎ macht ihn zum Textfeld (Enter oder „Speichern“ übernimmt, Esc bricht ab) */
function EinheitName({ name, umbenennen }: { name: string; umbenennen: (name: string) => void }) {
  const [text, setText] = useState<string | null>(null)
  if (text === null)
    return (
      <span className="lk-zeile">
        <h3>{name}</h3>
        <button type="button" className="lk-knopf" onClick={() => setText(name)} aria-label={`Einheit ${name} umbenennen`} title="Umbenennen">
          ✎
        </button>
      </span>
    )
  const fertig = () => {
    const neu = text.trim().slice(0, 60)
    if (neu && neu !== name) umbenennen(neu)
    setText(null)
  }
  return (
    <form
      className="lk-zeile"
      onSubmit={(e) => {
        e.preventDefault()
        fertig()
      }}
    >
      <input
        className="lk-feld"
        aria-label="Name der Einheit"
        value={text}
        maxLength={60}
        autoFocus
        onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => e.key === 'Escape' && setText(null)}
      />
      <button type="submit" className="lk-knopf lk-knopf--haupt" disabled={!text.trim()}>
        Speichern
      </button>
      <button type="button" className="lk-knopf" onClick={() => setText(null)}>
        Abbrechen
      </button>
    </form>
  )
}

/** Eine zugeteilte Aufgabe mit „Herausnehmen“ (ganze Klasse oder einzelne Pseudonyme antippen) */
function ZugeteiltZeile(props: {
  paket: Paket
  ganz: boolean
  haben: string[]
  seit: string
  bis: string | null
  einzelne: boolean
  schueler: Kind[]
  herausnehmen: (kinder: string[] | null) => void
  erste: boolean
  letzte: boolean
  hoch: () => void
  runter: () => void
  einheiten: Einheit[]
  einheitId: string | null
  onEinheit: (einheitId: string | null) => void
}) {
  const { paket, ganz, haben, seit, schueler } = props
  const [offen, setOffen] = useState(false)
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } = useSortable({ id: paket.id })
  const [wahl, setWahl] = useState<Set<string>>(new Set())
  const ohne = schueler.filter((s) => !haben.includes(s.id)).map((s) => s.id)
  function los(kinder: string[] | null) {
    setOffen(false)
    setWahl(new Set())
    props.herausnehmen(kinder)
  }
  const wer = ganz
    ? ohne.length === 0
      ? 'ganze Klasse'
      : `ganze Klasse außer ${namen(ohne, schueler)}`
    : `${haben.length === 1 ? '1 Schüler:in' : `${haben.length} Schüler:innen`}: ${namen(haben, schueler)}`

  return (
    <li ref={setNodeRef} className="lk-eintrag" data-zieht={isDragging || undefined} style={{ transform: CSS.Transform.toString(transform), transition }}>
      <span>
        <button type="button" className="lk-griff" aria-label={`${paket.titel} ziehen, um die Reihenfolge zu ändern`} {...attributes} {...listeners}>
          ⠿
        </button>
        <strong>{paket.titel}</strong>
        <br />
        <span className="lk-leise">
          {wer} · seit {datum(seit)}
          {props.bis ? ` · Hausaufgabe bis ${fristText(props.bis)}` : props.einzelne && ' · Hausaufgabe läuft noch für einzelne'}
        </span>
      </span>
      <span className="lk-knopfreihe">
        <button type="button" className="lk-knopf" disabled={props.erste} onClick={props.hoch} aria-label={`${paket.titel} nach oben`}>
          ↑
        </button>
        <button type="button" className="lk-knopf" disabled={props.letzte} onClick={props.runter} aria-label={`${paket.titel} nach unten`}>
          ↓
        </button>
        {props.einheiten.length > 0 && (
          <select className="lk-feld" aria-label={`Einheit von ${paket.titel}`} value={props.einheitId ?? ''} onChange={(e) => props.onEinheit(e.target.value || null)}>
            <option value="">ohne Einheit</option>
            {props.einheiten.map((e) => (
              <option key={e.id} value={e.id}>
                {e.name}
              </option>
            ))}
          </select>
        )}
        <button type="button" className="lk-knopf" aria-expanded={offen} onClick={() => setOffen(!offen)}>
          Herausnehmen {offen ? '▴' : '▾'}
        </button>
      </span>
      {offen && (
        <div className="lk-ganz">
          <p className="lk-leise">Herausnehmen blendet die Aufgabe nur aus. Ergebnisse und Lernstand bleiben erhalten.</p>
          <div className="lk-knopfreihe">
            <button
              type="button"
              className="lk-knopf"
              onClick={() => {
                if (window.confirm(`„${paket.titel}“ für alle in dieser Klasse herausnehmen?\n\nDie Ergebnisse bleiben erhalten.`)) los(null)
              }}
            >
              Für alle herausnehmen
            </button>
          </div>
          <p>Oder nur für einzelne Schüler:innen:</p>
          <div className="lk-chips" role="group" aria-label="Für wen herausnehmen?">
            {schueler
              .filter((s) => haben.includes(s.id))
              .map((s) => (
                <button
                  key={s.id}
                  type="button"
                  className="lk-knopf"
                  aria-pressed={wahl.has(s.id)}
                  onClick={() => {
                    const neu = new Set(wahl)
                    if (neu.has(s.id)) neu.delete(s.id)
                    else neu.add(s.id)
                    setWahl(neu)
                  }}
                >
                  {wahl.has(s.id) && '✓ '}
                  {s.pseudonym}
                </button>
              ))}
          </div>
          <div className="lk-knopfreihe">
            <button type="button" className="lk-knopf" disabled={wahl.size === 0} onClick={() => los([...wahl])}>
              Für {wahl.size === 1 ? '1 Ausgewählte:n' : `${wahl.size} Ausgewählte`} herausnehmen
            </button>
          </div>
        </div>
      )}
    </li>
  )
}

/** Fenster „Zuteilen“: Klasse wählen (nur eigene), Schüler:innen antippen (Standard: alle).
 *  Aus der Übungsliste (Jazz 2026-12-02): neueUebungen werden vorher zu einem neuen Paket mit eigenem Namen geschnürt. */
export function ZuteilenDialog(props: {
  pakete: Pick<Paket, 'id' | 'titel'>[]
  klasseId?: string
  neueUebungen?: { id: string; titel: string }[]
  onSchliessen: () => void
  onFertig: (text: string) => void
}) {
  const [klassen, setKlassen] = useState<Pick<Klasse, 'id' | 'name'>[]>([])
  const [klasseId, setKlasseId] = useState(props.klasseId ?? '')
  const [kinder, setKinder] = useState<Kind[] | null>(null)
  const [wahl, setWahl] = useState<Set<string>>(new Set())
  const [fehler, setFehler] = useState<string | null>(null)
  const [laeuft, setLaeuft] = useState(false)
  const neu = props.neueUebungen
  const [paketName, setPaketName] = useState(neu?.length === 1 ? neu[0].titel : '')
  // Einheit der gewählten Klasse: '' = ohne (bereits Einsortiertes bleibt, wo es ist), 'neu' = neue Einheit mit Namen
  const [einheiten, setEinheiten] = useState<Pick<Einheit, 'id' | 'name'>[]>([])
  const [einheitWahl, setEinheitWahl] = useState('')
  const [einheitName, setEinheitName] = useState('')
  const { onSchliessen } = props

  useEffect(() => {
    void supabase
      .from('klassen')
      .select('id, name')
      .order('name')
      .then(({ data, error }) => {
        if (error) return setFehler(fehlerText(error))
        setKlassen(data)
        // ohne vorgegebene Klasse (Paket- und Übungsliste): die erste
        setKlasseId((alt) => alt || (data[0]?.id ?? ''))
      })
  }, [])

  useEffect(() => {
    setKinder(null)
    setEinheiten([])
    setEinheitWahl('')
    if (!klasseId) return
    void supabase
      .from('einheiten')
      .select('id, name')
      .eq('klasse_id', klasseId)
      .order('position')
      .order('erstellt_am')
      .then(({ data, error }) => (error ? setFehler(fehlerText(error)) : setEinheiten(data)))
    void supabase
      .from('schueler')
      .select('id, pseudonym')
      .eq('klasse_id', klasseId)
      .then(({ data, error }) => {
        if (error) return setFehler(fehlerText(error))
        const liste = (data as Kind[]).sort((a, b) => a.pseudonym.localeCompare(b.pseudonym, 'de', { numeric: true }))
        setKinder(liste)
        setWahl(new Set(liste.map((k) => k.id)))
      })
  }, [klasseId])

  useEffect(() => {
    const taste = (e: KeyboardEvent) => e.key === 'Escape' && onSchliessen()
    window.addEventListener('keydown', taste)
    return () => window.removeEventListener('keydown', taste)
  }, [onSchliessen])

  const alle = !!kinder && wahl.size === kinder.length
  const klassenName = klassen.find((k) => k.id === klasseId)?.name ?? ''

  // Übungen aus der Übungsliste: erst ein Paket schnüren; scheitert das Füllen, wird das leere Paket wieder gelöscht
  async function paketSchnueren(): Promise<string | null> {
    if (!neu) return null
    const p = await supabase.from('pakete').insert({ titel: paketName.trim() }).select('id').single()
    if (p.error) return (setFehler(fehlerText(p.error)), null)
    const pa = await supabase.from('paket_aufgaben').insert(neu.map((a, i) => ({ paket_id: p.data.id, aufgabe_id: a.id, position: i })))
    if (pa.error) {
      await supabase.from('pakete').delete().eq('id', p.data.id)
      return (setFehler(fehlerText(pa.error)), null)
    }
    return p.data.id
  }

  async function zuteilen() {
    if (!kinder) return
    setLaeuft(true)
    const neueId = neu ? await paketSchnueren() : null
    if (neu && !neueId) return setLaeuft(false)
    const ids = neueId ? [neueId] : props.pakete.map((p) => p.id)
    const { error } = await supabase.rpc('zuteilen', { p_pakete: ids, p_klasse: klasseId, p_schueler: alle ? null : [...wahl] })
    if (error) return (setLaeuft(false), setFehler(fehlerText(error)))
    const einheit = await inEinheitLegen(ids)
    setLaeuft(false)
    if (einheit === null) return
    const was = neu ? `Das neue Paket „${paketName.trim()}“` : props.pakete.length === 1 ? `„${props.pakete[0].titel}“` : `${props.pakete.length} Pakete`
    const wo = einheit ? ` In der Einheit „${einheit}“.` : ''
    props.onFertig((alle ? `${was} an die ganze Klasse ${klassenName} zugeteilt.` : `${was} an ${namen([...wahl], kinder)} (Klasse ${klassenName}) zugeteilt.`) + wo)
  }

  /** Zugeteilte Pakete ans Ende der gewählten Einheit legen. Ergebnis: Name der Einheit, '' = ohne, null = Fehler */
  async function inEinheitLegen(ids: string[]): Promise<string | null> {
    if (!einheitWahl) return ''
    let id = einheitWahl
    let name = einheiten.find((e) => e.id === id)?.name ?? ''
    if (einheitWahl === 'neu') {
      name = einheitName.trim().slice(0, 60)
      const e = await supabase.from('einheiten').insert({ klasse_id: klasseId, name, position: einheiten.length }).select('id').single()
      if (e.error) return (setFehler(fehlerText(e.error)), null)
      id = e.data.id
    }
    const schon = await supabase.from('klassen_reihenfolge').select('paket_id', { count: 'exact', head: true }).eq('klasse_id', klasseId).eq('einheit_id', id)
    if (schon.error) return (setFehler(fehlerText(schon.error)), null)
    const start = schon.count ?? 0
    const r = await supabase.from('klassen_reihenfolge').upsert(ids.map((paket_id, i) => ({ klasse_id: klasseId, paket_id, einheit_id: id, position: start + i })))
    if (r.error) return (setFehler(fehlerText(r.error)), null)
    return name
  }

  return (
    <div className="lk-dialog-hinter" onClick={(e) => e.target === e.currentTarget && onSchliessen()}>
      <div className="lk-dialog" role="dialog" aria-modal="true" aria-labelledby="zuteilen-titel">
        <h2 id="zuteilen-titel">
          {neu ? (neu.length === 1 ? '1 Übung zuteilen' : `${neu.length} Übungen zuteilen`) : props.pakete.length === 1 ? '1 Paket zuteilen' : `${props.pakete.length} Pakete zuteilen`}
        </h2>
        <p className="lk-leise">{(neu ?? props.pakete).map((p) => p.titel).join(', ')}</p>
        {fehler && <p className="lk-hinweis" role="alert">{fehler}</p>}
        {neu && (
          <label>
            Name des Pakets (sehen auch die Schüler:innen)
            <input className="lk-feld" value={paketName} onChange={(e) => setPaketName(e.target.value)} maxLength={120} placeholder="z. B. Vorbereitung Klassenarbeit" required />
            <span className="lk-leise">Kinder bekommen Übungen immer in einem Paket. Es erscheint danach auch unter „Pakete“.</span>
          </label>
        )}
        <label>
          Klasse
          <select className="lk-feld" value={klasseId} onChange={(e) => setKlasseId(e.target.value)} autoFocus>
            {klassen.map((k) => (
              <option key={k.id} value={k.id}>
                {k.name}
              </option>
            ))}
          </select>
        </label>
        <label>
          Einheit
          <select className="lk-feld" value={einheitWahl} onChange={(e) => setEinheitWahl(e.target.value)}>
            <option value="">ohne Einheit</option>
            {einheiten.map((e) => (
              <option key={e.id} value={e.id}>
                {e.name}
              </option>
            ))}
            <option value="neu">+ neue Einheit …</option>
          </select>
        </label>
        {einheitWahl === 'neu' && (
          <label>
            Name der neuen Einheit (sehen auch die Schüler:innen)
            <input className="lk-feld" value={einheitName} onChange={(e) => setEinheitName(e.target.value)} maxLength={60} placeholder="z. B. Vorbereitung Klassenarbeit" required />
          </label>
        )}
        {kinder === null ? (
          <p className="lk-leise" role="status">Lädt …</p>
        ) : kinder.length === 0 ? (
          <p>In dieser Klasse gibt es noch keine Schüler:innen. Neue Schüler:innen bekommen die Aufgabe automatisch.</p>
        ) : (
          <>
            <label className="lk-wahlzeile">
              <input type="checkbox" checked={alle} onChange={() => setWahl(alle ? new Set() : new Set(kinder.map((k) => k.id)))} />
              alle auswählen
            </label>
            <div className="lk-chips" role="group" aria-label="Für wen?">
              {kinder.map((k) => (
                <button
                  key={k.id}
                  type="button"
                  className="lk-knopf"
                  aria-pressed={wahl.has(k.id)}
                  onClick={() => {
                    const neu = new Set(wahl)
                    if (neu.has(k.id)) neu.delete(k.id)
                    else neu.add(k.id)
                    setWahl(neu)
                  }}
                >
                  {wahl.has(k.id) && '✓ '}
                  {k.pseudonym}
                </button>
              ))}
            </div>
            <p className="lk-leise">
              {alle
                ? 'Die ganze Klasse bekommt die Aufgabe. Neue Schüler:innen dieser Klasse bekommen sie automatisch mit.'
                : 'Nur die Ausgewählten bekommen die Aufgabe.'}
            </p>
          </>
        )}
        <div className="lk-knopfreihe">
          <button type="button" className="lk-knopf" onClick={onSchliessen}>
            Abbrechen
          </button>
          <button type="button" className="lk-knopf lk-knopf--haupt" disabled={laeuft || !kinder || (kinder.length > 0 && wahl.size === 0) || (!!neu && !paketName.trim()) || (einheitWahl === 'neu' && !einheitName.trim())} onClick={() => void zuteilen()}>
            Zuteilen
          </button>
        </div>
      </div>
    </div>
  )
}
