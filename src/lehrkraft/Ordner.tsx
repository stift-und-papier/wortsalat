// Ordner für Übungen, Erklärungen und Pakete (Jazz 2026-11-30): eine Ebene, je Liste eigene Ordner.
// Übersicht = Ordner-Kacheln + Einträge ohne Ordner; im Ordner = Pfad, Umbenennen, Löschen. Suche geht über alle Ordner.
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { fehlerText } from '../lib/fehler'
import { supabase } from '../lib/supabase'
import { useGemerkt } from './ListenFilter'

export type OrdnerListe = 'uebungen' | 'erklaerungen' | 'pakete'
export type Ordner = { id: string; name: string }

/** Ordner einer Liste und der gerade offene (bleibt bis zum Schließen des Fensters gemerkt, wie Suche und Filter) */
export function useOrdner(liste: OrdnerListe, setFehler: (text: string) => void) {
  const [ordner, setOrdner] = useState<Ordner[] | null>(null)
  const [offenId, setOffen] = useGemerkt<string | null>(`ordner-${liste}`, null)
  const laden = useCallback(
    () =>
      void supabase
        .from('ordner')
        .select('id, name')
        .eq('liste', liste)
        .order('name')
        .then(({ data, error }) => (error ? setFehler(fehlerText(error)) : setOrdner(data))),
    [liste, setFehler],
  )
  useEffect(laden, [laden])
  // gemerkter Ordner wurde gelöscht: Merker leeren, sonst legt „+ Neu …“ in einen fehlenden Ordner an
  useEffect(() => {
    if (ordner && offenId && !ordner.some((o) => o.id === offenId)) setOffen(null)
  }, [ordner, offenId, setOffen])
  // noch nicht geladen: gemerkten Ordner annehmen (kein Aufblitzen der Übersicht); gelöschter Ordner = Übersicht
  const offen = ordner ? (ordner.find((o) => o.id === offenId) ?? null) : offenId ? { id: offenId, name: '' } : null
  /** Ordner eines Eintrags; einer, den es nicht mehr gibt (gerade gelöscht), zählt als „ohne Ordner“ */
  const ordnerVon = (id: string | null | undefined) => (id && (!ordner || ordner.some((o) => o.id === id)) ? id : null)
  return { ordner: ordner ?? [], offen, setOffen, laden, ordnerVon }
}

/** Neuer Eintrag landet im Ordner, der in der Liste gerade offen ist (Editor liest denselben Merker) */
export function useOffenerOrdner(liste: OrdnerListe) {
  return useGemerkt<string | null>(`ordner-${liste}`, null)[0]
}

type KopfProps = {
  liste: OrdnerListe
  /** „Übungen“, „Erklärungen“, „Pakete“ */
  titel: string
  ordner: Ordner[]
  offen: Ordner | null
  setOffen: (id: string | null) => void
  laden: () => void
  /** Anzahl der Einträge je Ordner-id */
  anzahl: Map<string | null, number>
  setFehler: (text: string | null) => void
}

/** Übersicht: Kacheln je Ordner und „+ Neuer Ordner“. Im Ordner: zurück, Name, Umbenennen, Löschen. */
export function OrdnerKopf({ liste, titel, ordner, offen, setOffen, laden, anzahl, setFehler }: KopfProps) {
  async function ausfuehren(auftrag: PromiseLike<{ error: unknown }>) {
    const { error } = await auftrag
    if (error) setFehler(fehlerText(error))
    else {
      setFehler(null)
      laden()
    }
  }
  function neu() {
    const name = window.prompt('Name des neuen Ordners (z. B. Konjunktionen):')?.trim()
    if (name) void ausfuehren(supabase.from('ordner').insert({ liste, name: name.slice(0, 60) }))
  }

  if (offen)
    return (
      <div className="lk-ordner-kopf">
        <button type="button" className="lk-zurueck" onClick={() => setOffen(null)}>
          ← Alle {titel}
        </button>
        <h2>📁 {offen.name}</h2>
        <div className="lk-knopfreihe">
          <button
            type="button"
            className="lk-knopf"
            onClick={() => {
              const name = window.prompt('Neuer Name des Ordners:', offen.name)?.trim()
              if (name && name !== offen.name) void ausfuehren(supabase.from('ordner').update({ name: name.slice(0, 60) }).eq('id', offen.id))
            }}
          >
            Umbenennen
          </button>
          <button
            type="button"
            className="lk-knopf"
            onClick={() => {
              if (window.confirm(`Ordner „${offen.name}“ löschen?\n\nEs wird nichts anderes gelöscht. Der Inhalt erscheint danach wieder in der Liste ohne Ordner.`))
                void ausfuehren(supabase.from('ordner').delete().eq('id', offen.id))
            }}
          >
            Ordner löschen
          </button>
        </div>
      </div>
    )

  return (
    <div className="lk-ordner" role="group" aria-label="Ordner">
      {ordner.map((o) => (
        <button key={o.id} type="button" className="lk-ordner__kachel" onClick={() => setOffen(o.id)}>
          <strong>📁 {o.name}</strong>
          <span className="lk-leise">{anzahl.get(o.id) ?? 0} darin</span>
        </button>
      ))}
      <button type="button" className="lk-ordner__kachel lk-ordner__kachel--neu" onClick={neu}>
        + Neuer Ordner
      </button>
    </div>
  )
}

/** Leiste über der Liste, sobald etwas angekreuzt ist: ausgewählte Einträge in einen Ordner (oder heraus) */
export function Verschieben({
  tabelle,
  ids,
  ordner,
  onFertig,
  setFehler,
  children,
}: {
  tabelle: 'aufgaben' | 'pakete'
  ids: string[]
  ordner: Ordner[]
  onFertig: (ziel: string | null) => void
  setFehler: (text: string | null) => void
  /** weitere Knöpfe für die Auswahl (z. B. „Klasse zuteilen …“) */
  children?: ReactNode
}) {
  const [ziel, setZiel] = useState('')
  if (ids.length === 0) return null
  return (
    <div className="lk-zeile lk-verschieben" role="group" aria-label="Ausgewählte verschieben">
      <strong>{ids.length === 1 ? '1 ausgewählt' : `${ids.length} ausgewählt`}</strong>
      <label>
        Verschieben nach
        <select className="lk-feld" value={ziel} onChange={(e) => setZiel(e.target.value)}>
          <option value="">ohne Ordner</option>
          {ordner.map((o) => (
            <option key={o.id} value={o.id}>
              {o.name}
            </option>
          ))}
        </select>
      </label>
      <button
        type="button"
        className="lk-knopf lk-knopf--haupt"
        onClick={async () => {
          const { error } = await supabase
            .from(tabelle)
            .update({ ordner_id: ziel || null })
            .in('id', ids)
          if (error) return setFehler(fehlerText(error))
          setFehler(null)
          onFertig(ziel || null)
        }}
      >
        Verschieben
      </button>
      {children}
    </div>
  )
}

/** Auswahlfeld „Ordner“ im Editor */
export function OrdnerWahl({ liste, wert, onChange }: { liste: OrdnerListe; wert: string | null; onChange: (id: string | null) => void }) {
  const [ordner, setOrdner] = useState<Ordner[]>([])
  useEffect(() => {
    void supabase
      .from('ordner')
      .select('id, name')
      .eq('liste', liste)
      .order('name')
      .then(({ data }) => setOrdner(data ?? []))
  }, [liste])
  if (ordner.length === 0) return null
  return (
    <label>
      Ordner (sehen nur Sie)
      <select className="lk-feld" value={wert ?? ''} onChange={(e) => onChange(e.target.value || null)}>
        <option value="">ohne Ordner</option>
        {ordner.map((o) => (
          <option key={o.id} value={o.id}>
            {o.name}
          </option>
        ))}
      </select>
    </label>
  )
}

/** Ankreuzfeld zum Auswählen mit 48-px-Tippfläche */
export function Kaestchen({ name, an, onChange }: { name: string; an: boolean; onChange: (an: boolean) => void }) {
  return (
    <label className="lk-kaestchen">
      <input type="checkbox" aria-label={name} checked={an} onChange={(e) => onChange(e.target.checked)} />
    </label>
  )
}

/** Ordner als Filter in Auswahlfenstern („Paket → Hinzufügen“, „Klasse → Pakete“): '' = alle, 'ohne' = ohne Ordner, sonst Ordner-id */
export function OrdnerFilter({ liste, wert, onChange }: { liste: OrdnerListe; wert: string; onChange: (wert: string) => void }) {
  const [ordner, setOrdner] = useState<Ordner[]>([])
  useEffect(() => {
    void supabase
      .from('ordner')
      .select('id, name')
      .eq('liste', liste)
      .order('name')
      .then(({ data }) => setOrdner(data ?? []))
  }, [liste])
  if (ordner.length === 0) return null
  return (
    <label className="lk-auswahl__sortieren">
      Ordner
      <select className="lk-feld" value={wert} onChange={(e) => onChange(e.target.value)}>
        <option value="">alle Ordner</option>
        <option value="ohne">ohne Ordner</option>
        {ordner.map((o) => (
          <option key={o.id} value={o.id}>
            {o.name}
          </option>
        ))}
      </select>
    </label>
  )
}

/** Passt ein Eintrag zum Ordner-Filter? */
export const imOrdner = (wert: string, ordnerId: string | null | undefined) => !wert || (wert === 'ohne' ? !ordnerId : ordnerId === wert)
