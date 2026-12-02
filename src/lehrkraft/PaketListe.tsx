// alt (Übungswiese), auf die Lehrkraft-Ansicht „ruhig“ (lk-*) umgestellt
import { useEffect, useState } from 'react'
import { fehlerText } from '../lib/fehler'
import { LEERER_FILTER, passt } from '../lib/filter'
import { gehe } from '../lib/router'
import { supabase } from '../lib/supabase'
import type { Paket } from '../lib/typen'
import { ListenFilter, useKompetenzen } from './ListenFilter'
import { PaketTags, TagAuswahl } from './PaketTags'
import { Kaestchen, OrdnerKopf, useOrdner, useOffenerOrdner, Verschieben } from './Ordner'
import { ZuteilenDialog } from './KlassenAufgaben'

// Kompetenzen eines Pakets = die seiner Aufgaben
type PaketMitAnzahl = Paket & {
  paket_aufgaben: { aufgaben: { aufgabe_kompetenzen: { kompetenz_id: string }[] } | null }[]
  zuweisungen: { count: number }[]
}

export function PaketListe() {
  const [pakete, setPakete] = useState<PaketMitAnzahl[] | null>(null)
  const [fehler, setFehler] = useState<string | null>(null)
  const [filter, setFilter] = useState(LEERER_FILTER)
  const kompetenzen = useKompetenzen(setFehler)

  useEffect(() => {
    void supabase
      .from('pakete')
      .select('*, paket_aufgaben(aufgaben(aufgabe_kompetenzen(kompetenz_id))), zuweisungen(count)')
      .eq('archiviert', false) // Übungsumbau: alte Pakete sind archiviert
      .is('zuweisungen.entfernt_am', null) // herausgenommene Zuteilungen zählen nicht
      .order('erstellt_am', { ascending: false })
      .then(({ data, error }) => (error ? setFehler(fehlerText(error)) : setPakete(data as PaketMitAnzahl[])))
  }, [])

  const ids = (p: PaketMitAnzahl) => [...new Set(p.paket_aufgaben.flatMap((pa) => pa.aufgaben?.aufgabe_kompetenzen.map((z) => z.kompetenz_id) ?? []))]
  // Ordner (Jazz 2026-11-30): ohne Suche/Filter nur der offene Ordner bzw. alles ohne Ordner
  const { ordner, offen, setOffen, laden, ordnerVon } = useOrdner('pakete', setFehler)
  const [gewaehlt, setGewaehlt] = useState<string[]>([])
  const [zuteilen, setZuteilen] = useState(false)
  const [meldung, setMeldung] = useState<string | null>(null)
  const sucht = JSON.stringify(filter) !== JSON.stringify(LEERER_FILTER)
  const ordnerName = new Map(ordner.map((o) => [o.id, o.name]))
  const anzahl = new Map<string | null, number>()
  for (const p of pakete ?? []) anzahl.set(ordnerVon(p.ordner_id), (anzahl.get(ordnerVon(p.ordner_id)) ?? 0) + 1)
  const gefiltert = pakete?.filter((p) => (sucht ? passt(p.titel, ids(p), filter, kompetenzen, p.zweige) : ordnerVon(p.ordner_id) === (offen?.id ?? null)))
  const verwendet = [...new Set((pakete ?? []).flatMap(ids))].flatMap((id) => kompetenzen.get(id) ?? [])

  return (
    <>
      <h1>Pakete</h1>
      <p className="lk-leise">Ein Paket bündelt mehrere Übungen. Pakete weisen Sie Klassen oder einzelnen Schüler:innen zu.</p>
      <div className="lk-knopfreihe">
        <a className="lk-knopf lk-knopf--haupt" href="#/lehrkraft/pakete/neu">
          + Neues Paket
        </a>
      </div>
      {fehler && <p className="lk-hinweis" role="alert">{fehler}</p>}
      {meldung && <p className="lk-erfolg" role="status">{meldung}</p>}
      {pakete && pakete.length > 0 && (
        <ListenFilter filter={filter} onChange={setFilter} verwendet={verwendet} treffer={gefiltert?.length ?? 0} gesamt={pakete.length} suchText="Paketname …" />
      )}
      {sucht ? (
        <p className="lk-leise">Suche und Filter gelten für alle Ordner.</p>
      ) : (
        <OrdnerKopf
          liste="pakete"
          titel="Pakete"
          ordner={ordner}
          offen={offen}
          setOffen={(id) => {
            setOffen(id)
            setGewaehlt([])
          }}
          laden={laden}
          anzahl={anzahl}
          setFehler={setFehler}
        />
      )}
      <Verschieben
        tabelle="pakete"
        ids={gewaehlt}
        ordner={ordner}
        setFehler={setFehler}
        onFertig={(ziel) => {
          setPakete((alt) => alt && alt.map((p) => (gewaehlt.includes(p.id) ? { ...p, ordner_id: ziel } : p)))
          setGewaehlt([])
        }}
      >
        <button type="button" className="lk-knopf" onClick={() => setZuteilen(true)}>
          Klasse zuteilen …
        </button>
      </Verschieben>
      {gefiltert === undefined ? (
        <p className="lk-leise" role="status">Lädt …</p>
      ) : pakete?.length === 0 ? (
        <p>Noch keine Pakete. Legen Sie mit „Neues Paket“ das erste an.</p>
      ) : gefiltert.length === 0 ? (
        <p>{sucht ? 'Kein Paket passt zu diesem Filter.' : offen ? 'Dieser Ordner ist leer. Kreuzen Sie in der Übersicht Pakete an und verschieben Sie sie hierher.' : 'Alle Pakete liegen in Ordnern.'}</p>
      ) : (
        <ul className="lk-liste lk-liste--waehlbar">
          {gefiltert.map((p) => (
            <li key={p.id}>
              <Kaestchen name={`„${p.titel}“ auswählen`} an={gewaehlt.includes(p.id)} onChange={(an) => setGewaehlt((alt) => (an ? [...alt, p.id] : alt.filter((id) => id !== p.id)))} />
              <a className="lk-eintrag" href={`#/lehrkraft/pakete/${p.id}`}>
                <strong>
                  {p.titel}
                  {sucht && ordnerVon(p.ordner_id) && <span className="lk-leise lk-ordner-name">📁 {ordnerName.get(p.ordner_id ?? '')}</span>}
                </strong>
                <span className="lk-leise">
                  {p.paket_aufgaben.length} Übungen ·{' '}
                  {(p.zuweisungen[0]?.count ?? 0) === 0 ? 'noch nicht zugewiesen' : `${p.zuweisungen[0].count}× zugewiesen`}
                </span>
                <PaketTags jahrgaenge={p.jahrgaenge} zweige={p.zweige} />
              </a>
            </li>
          ))}
        </ul>
      )}
      {zuteilen && (
        <ZuteilenDialog
          pakete={(pakete ?? []).filter((p) => gewaehlt.includes(p.id))}
          onSchliessen={() => setZuteilen(false)}
          onFertig={(text) => {
            setZuteilen(false)
            setGewaehlt([])
            setFehler(null)
            setMeldung(text)
          }}
        />
      )}
    </>
  )
}

// Eigene Seite: Titel und Tags festlegen; danach geht es zum Paket, wo die Aufgaben hinzukommen
export function NeuesPaket() {
  const [titel, setTitel] = useState('')
  const ordnerId = useOffenerOrdner('pakete') // neues Paket landet im gerade offenen Ordner
  const [tags, setTags] = useState<Pick<Paket, 'jahrgaenge' | 'zweige'>>({ jahrgaenge: [], zweige: [] })
  const [fehler, setFehler] = useState<string | null>(null)

  return (
    <>
      <a className="lk-zurueck" href="#/lehrkraft/pakete">
        ← Alle Pakete
      </a>
      <h1>Neues Paket</h1>
      <p className="lk-leise">Geben Sie dem Paket einen Namen. Danach wählen Sie die Übungen aus.</p>
      {fehler && <p className="lk-hinweis" role="alert">{fehler}</p>}
      <form
        className="lk-abschnitt"
        onSubmit={async (e) => {
          e.preventDefault()
          const { data, error } = await supabase.from('pakete').insert({ titel: titel.trim(), ...tags, ordner_id: ordnerId }).select('id').single()
          if (error) setFehler(fehlerText(error))
          else gehe(`/lehrkraft/pakete/${data.id}`)
        }}
      >
        <div className="lk-zeile">
          <label>
            Titel
            <input className="lk-feld" value={titel} onChange={(e) => setTitel(e.target.value)} placeholder="z. B. das oder dass, Übung 1" required maxLength={120} />
          </label>
        </div>
        <TagAuswahl wert={tags} onChange={setTags} />
        <div className="lk-knopfreihe">
          <button className="lk-knopf lk-knopf--haupt">Anlegen und Übungen wählen</button>
        </div>
      </form>
    </>
  )
}
