import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { KERNCURRICULA, type Kerncurriculum } from '../lib/csv'
import { fehlerText } from '../lib/fehler'
import { erzeugePseudonyme, pseudonymListeLesen } from '../lib/pseudonyme'
import { gehe, schuelerLink } from '../lib/router'
import { supabase } from '../lib/supabase'
import type { Klasse, Schueler } from '../lib/typen'
import { FreigebenKlasse } from './Freigeben'
import { KlassenAufgaben } from './KlassenAufgaben'

// alt (Übungswiese), gekürzt: Klasse umbenennen, KC wählen, Pseudonyme anlegen/umbenennen/löschen, (feste Sterne-Stufe entfällt seit 2026-11-17: alle sehen alle Übungen)
// Dazu Lernstand (Phase 7) und „Ergebnisse zurücksetzen“ (alt).
export function KlasseDetail({ klasseId, reiter = 'schueler' }: { klasseId: string; reiter?: 'schueler' | 'aufgaben' | 'hausaufgaben' | 'einstellungen' }) {
  const [klasse, setKlasse] = useState<Klasse | null>(null)
  const [schueler, setSchueler] = useState<Schueler[]>([])
  const [fehler, setFehler] = useState<string | null>(null)
  const [meldung, setMeldung] = useState<string | null>(null)
  const [klassenname, setKlassenname] = useState('')
  const [anzahl, setAnzahl] = useState(25)
  const [liste, setListe] = useState('')
  const [modus, setModus] = useState<'automatisch' | 'liste'>('automatisch')
  const [konto, setKonto] = useState<Map<string, number>>(new Map())
  const [gewaehlt, setGewaehlt] = useState<Set<string>>(new Set())
  const [geschenk, setGeschenk] = useState(20)
  const [notiz, setNotiz] = useState('')
  const [fenster, setFenster] = useState<'muenzen' | 'hinzufuegen' | null>(null)

  const laden = useCallback(async () => {
    const [k, s] = await Promise.all([
      // alle Spalten: jahrgang gibt es erst nach der Migration klasse_jahrgang
      supabase.from('klassen').select('*').eq('id', klasseId).single(),
      supabase.from('schueler').select('id, klasse_id, pseudonym, token, stufe_manuell').eq('klasse_id', klasseId),
    ])
    if (k.error || s.error) return setFehler(fehlerText(k.error ?? s.error))
    setKlasse(k.data as Klasse)
    setKlassenname((k.data as Klasse).name)
    setSchueler((s.data as Schueler[]).sort((a, b) => a.pseudonym.localeCompare(b.pseudonym, 'de', { numeric: true })))
    // Kontostand je Person = Summe der Münz-Ereignisse
    const m = await supabase.from('muenz_ereignisse').select('schueler_id, muenzen').in('schueler_id', (s.data as Schueler[]).map((x) => x.id))
    if (!m.error) {
      const summe = new Map<string, number>()
      for (const e of m.data) summe.set(e.schueler_id, (summe.get(e.schueler_id) ?? 0) + e.muenzen)
      setKonto(summe)
    }
  }, [klasseId])

  useEffect(() => {
    void laden()
  }, [laden])

  // Führt eine Änderung aus; bei Erfolg Meldung zeigen und neu laden.
  async function aendern(auftrag: PromiseLike<{ error: unknown }>, erfolg?: string) {
    const { error } = await auftrag
    if (error) return setFehler(fehlerText(error))
    setFehler(null)
    setMeldung(erfolg ?? null)
    void laden()
  }

  function hinzufuegen(namen: string[], doppelt: string[] = []) {
    const uebersprungen = doppelt.length ? ` Übersprungen, weil schon vorhanden: ${doppelt.join(', ')}` : ''
    if (namen.length === 0) return setMeldung(`Niemand angelegt.${uebersprungen}`)
    return aendern(
      supabase.from('schueler').insert(namen.map((pseudonym) => ({ klasse_id: klasseId, pseudonym }))),
      `${namen.length} Schüler:innen angelegt.${uebersprungen}`,
    )
  }

  function umbenennen(s: Schueler, neu: string) {
    if (!neu.trim() || neu.trim() === s.pseudonym) return
    void aendern(supabase.from('schueler').update({ pseudonym: neu.trim() }).eq('id', s.id), `Umbenannt in ${neu.trim()}.`)
  }

  function loeschen(s: Schueler) {
    if (!window.confirm(`${s.pseudonym} wirklich löschen?\n\nDer Link funktioniert dann nicht mehr, alle Ergebnisse sind endgültig weg.`)) return
    void aendern(supabase.from('schueler').delete().eq('id', s.id), `${s.pseudonym} gelöscht.`)
  }

  // alt (Übungswiese): Ergebnisse zurücksetzen – Pseudonym, Link und fest eingestellte Stufe bleiben.
  function zuruecksetzen(liste: Schueler[], erfolg: string) {
    void aendern(supabase.rpc('ergebnisse_zuruecksetzen', { p_schueler: liste.map((s) => s.id) }), erfolg)
  }

  function einzelnZuruecksetzen(s: Schueler) {
    const ok = window.confirm(
      `Ergebnisse von ${s.pseudonym} zurücksetzen?\n\nAlle Antworten und der Lernstand werden endgültig gelöscht. Münzen und Farm bleiben, Pseudonym und Link auch.`,
    )
    if (ok) zuruecksetzen([s], `Ergebnisse von ${s.pseudonym} zurückgesetzt.`)
  }

  function klasseZuruecksetzen() {
    if (!klasse) return
    const eingabe = window.prompt(
      `Die Ergebnisse aller ${schueler.length} Schüler:innen der Klasse „${klasse.name}“ zurücksetzen?\n\nAlle Antworten und der Lernstand werden endgültig gelöscht. Münzen und Farm bleiben, Pseudonyme und Links auch. Zur Bestätigung den Klassennamen eintippen:`,
    )
    if (eingabe?.trim() === klasse.name) zuruecksetzen(schueler, `Ergebnisse der Klasse „${klasse.name}“ zurückgesetzt.`)
  }

  // Münzen schenken (Lehrkraft, z. B. für Mitarbeit) – an die Ausgewählten oder an alle
  function schenken(liste: Schueler[]) {
    if (liste.length === 0) return
    const wem = liste.length === schueler.length ? 'allen' : liste.length === 1 ? liste[0].pseudonym : `${liste.length} Schüler:innen`
    void aendern(
      supabase.rpc('muenzen_schenken', { p_schueler: liste.map((x) => x.id), p_muenzen: geschenk, p_notiz: notiz }),
      `${geschenk} Münzen an ${wem} vergeben.`,
    )
    setGewaehlt(new Set())
    setNotiz('')
    setFenster(null)
  }

  async function klasseLoeschen() {
    if (!klasse) return
    const eingabe = window.prompt(
      `Die Klasse „${klasse.name}“ mit allen ${schueler.length} Schüler:innen und allen Ergebnissen endgültig löschen?\n\nZur Bestätigung den Klassennamen eintippen:`,
    )
    if (eingabe?.trim() !== klasse.name) return
    const { error } = await supabase.from('klassen').delete().eq('id', klasse.id)
    if (error) setFehler(fehlerText(error))
    else gehe('/lehrkraft/klassen')
  }

  async function linkKopieren(s: Schueler) {
    try {
      await navigator.clipboard.writeText(schuelerLink(s.token))
      setMeldung(`Link von ${s.pseudonym} kopiert.`)
    } catch {
      window.prompt('Link zum Kopieren:', schuelerLink(s.token))
    }
  }

  if (!klasse) return fehler ? <p className="lk-hinweis" role="alert">{fehler}</p> : <p className="lk-leise" role="status">Lädt …</p>
  const vorhanden = schueler.map((s) => s.pseudonym)

  // Jazz 2026-11-30: eine Reiterreihe; Seltenes (Name, KC, Zurücksetzen, Löschen) unter „Einstellungen“
  const REITER = [
    ['schueler', 'Schüler:innen', ''],
    ['aufgaben', 'Aufgaben', '/aufgaben'],
    ['hausaufgaben', 'Hausaufgaben', '/hausaufgaben'],
    ['einstellungen', 'Einstellungen', '/einstellungen'],
  ] as const
  const kopf = (
    <>
      <a className="lk-zurueck" href="#/lehrkraft/klassen">← Alle Klassen</a>
      <h1>Klasse {klasse.name}</h1>
      <div className="lk-reiter" role="group" aria-label="Bereich der Klasse">
        {REITER.map(([wert, name, pfad]) => (
          <button key={wert} type="button" className="lk-knopf" aria-pressed={reiter === wert} onClick={() => gehe(`/lehrkraft/klassen/${klasseId}${pfad}`)}>
            {name}
          </button>
        ))}
      </div>
      {fehler && <p className="lk-hinweis" role="alert">{fehler}</p>}
      {meldung && <p className="lk-erfolg" role="status">{meldung}</p>}
    </>
  )
  if (reiter === 'aufgaben' || reiter === 'hausaufgaben')
    return (
      <>
        {kopf}
        <KlassenAufgaben klasse={klasse} schueler={schueler} ansicht={reiter} />
      </>
    )

  if (reiter === 'einstellungen')
    return (
      <>
        {kopf}
        <form
          className="lk-zeile"
          onSubmit={(e) => {
            e.preventDefault()
            void aendern(supabase.from('klassen').update({ name: klassenname.trim() }).eq('id', klasse.id), 'Name gespeichert.')
          }}
        >
          <label>
            Name der Klasse
            <input className="lk-feld" value={klassenname} onChange={(e) => setKlassenname(e.target.value)} required maxLength={60} />
          </label>
          <button className="lk-knopf" disabled={klassenname.trim() === klasse.name}>Umbenennen</button>
          <label>
            Kerncurriculum
            <select
              className="lk-feld"
              value={klasse.kerncurriculum}
              onChange={(e) =>
                void aendern(supabase.from('klassen').update({ kerncurriculum: e.target.value as Kerncurriculum }).eq('id', klasse.id), 'Kerncurriculum gespeichert.')
              }
            >
              {KERNCURRICULA.map((k) => (
                <option key={k}>{k}</option>
              ))}
            </select>
          </label>
          {/* Jazz 2026-11-14: Schüler:innen sehen unter „Erklärungen“ nur die Seiten ihres Jahrgangs; ohne Angabe alle */}
          <label>
            Jahrgang
            <select
              className="lk-feld"
              value={klasse.jahrgang ?? ''}
              onChange={(e) =>
                void aendern(supabase.from('klassen').update({ jahrgang: e.target.value ? Number(e.target.value) : null }).eq('id', klasse.id), 'Jahrgang gespeichert.')
              }
            >
              <option value="">nicht festgelegt</option>
              {[5, 6, 7, 8, 9, 10].map((j) => (
                <option key={j}>{j}</option>
              ))}
            </select>
          </label>
        </form>
        <section className="lk-abschnitt">
          <h2>Ergebnisse zurücksetzen</h2>
          <p className="lk-leise">
            Zum Beispiel am Schuljahresende: Löscht alle Antworten und den Lernstand der Klasse endgültig. Münzen und Farm der Kinder bleiben, Pseudonyme und Links auch.
          </p>
          <div>
            <button type="button" className="lk-knopf" disabled={schueler.length === 0} onClick={klasseZuruecksetzen}>
              Ergebnisse der Klasse „{klasse.name}“ zurücksetzen
            </button>
          </div>
        </section>
        <section className="lk-abschnitt">
          <h2>Klasse löschen</h2>
          <p className="lk-leise">Löscht die Klasse, alle Schüler:innen und alle Ergebnisse endgültig.</p>
          <div>
            <button type="button" className="lk-knopf lk-knopf--gefahr" onClick={() => void klasseLoeschen()}>
              Klasse „{klasse.name}“ löschen
            </button>
          </div>
        </section>
      </>
    )

  return (
    <>
      {kopf}
      {/* Aktionsleiste: alles Häufige oben, Münzen und Hinzufügen öffnen ein Fenster */}
      <div className="lk-knopfreihe">
        {schueler.length > 0 && (
          <>
            <a className="lk-knopf lk-knopf--haupt" href={`#/lehrkraft/klassen/${klasse.id}/links`}>
              Linkliste mit QR-Codes
            </a>
            <a className="lk-knopf lk-knopf--gut" href={`#/lehrkraft/klassen/${klasse.id}/lernstand`}>
              Lernstand der Klasse
            </a>
            <button type="button" className="lk-knopf" onClick={() => setFenster('muenzen')}>
              Münzen vergeben
            </button>
          </>
        )}
        <button type="button" className="lk-knopf" onClick={() => setFenster('hinzufuegen')}>
          + Schüler:innen
        </button>
      </div>

      {schueler.length === 0 ? (
        <p>Noch keine Schüler:innen in dieser Klasse. Legen Sie mit „+ Schüler:innen“ welche an.</p>
      ) : (
        <div className="lk-rollen">
          <table className="lk-tabelle lk-tabelle--dicht">
            <thead>
              <tr>
                <th>Pseudonym</th>
                <th>Link</th>
                <th>Münzen</th>
                <th><span className="lk-unsichtbar">Weitere Aktionen</span></th>
              </tr>
            </thead>
            <tbody>
              {schueler.map((s) => (
                <tr key={s.id}>
                  <td>
                    {/* Pseudonym antippen = Lernstand der Person (spart eine Knopfspalte) */}
                    <a href={`#/lehrkraft/schueler/${s.id}`} aria-label={`Lernstand von ${s.pseudonym}`}>
                      {s.pseudonym}
                    </a>
                  </td>
                  <td>
                    <button type="button" className="lk-knopf" onClick={() => void linkKopieren(s)}>
                      Kopieren
                    </button>
                  </td>
                  <td>
                    <span className="lk-muenzen">{konto.get(s.id) ?? 0}</span>
                  </td>
                  <td>
                    {/* Seltene Aktionen im Menü, damit jede Zeile einzeilig bleibt */}
                    <details className="lk-mehr">
                      <summary className="lk-knopf" aria-label={`Weitere Aktionen für ${s.pseudonym}`}>
                        ⋯ Mehr
                      </summary>
                      <div className="lk-mehr__liste">
                        <a className="lk-knopf" href={schuelerLink(s.token)} target="_blank" rel="noreferrer">
                          Öffnen
                        </a>
                        <button type="button" className="lk-knopf" onClick={() => umbenennen(s, window.prompt(`Neues Pseudonym für ${s.pseudonym}:`, s.pseudonym) ?? '')}>
                          Umbenennen
                        </button>
                        <button type="button" className="lk-knopf" onClick={() => einzelnZuruecksetzen(s)}>
                          Zurücksetzen
                        </button>
                        <button type="button" className="lk-knopf lk-knopf--gefahr" onClick={() => loeschen(s)}>
                          Löschen
                        </button>
                      </div>
                    </details>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {schueler.length > 0 && <p className="lk-leise">Pseudonym antippen: Lernstand ansehen. Umbenennen unter „⋯ Mehr“.</p>}

      {schueler.length > 0 && <FreigebenKlasse schueler={schueler} />}

      {fenster === 'muenzen' && (
        <Fenster titel="Münzen vergeben" onSchliessen={() => setFenster(null)}>
          <p className="lk-leise">
            Zum Beispiel für gute Mitarbeit. Tippen Sie an, wer Münzen bekommt. Die Nachricht erscheint beim nächsten Öffnen der App zusammen mit den Münzen.
          </p>
          <div className="lk-chips lk-chips--raster" role="group" aria-label="Wer bekommt Münzen?">
            {schueler.map((x) => (
              <button
                key={x.id}
                type="button"
                className="lk-knopf"
                aria-pressed={gewaehlt.has(x.id)}
                onClick={() => {
                  const neu = new Set(gewaehlt)
                  if (neu.has(x.id)) neu.delete(x.id)
                  else neu.add(x.id)
                  setGewaehlt(neu)
                }}
              >
                {gewaehlt.has(x.id) && '✓ '}
                {x.pseudonym}
              </button>
            ))}
          </div>
          <form
            className="lk-zeile"
            onSubmit={(e) => {
              e.preventDefault()
              schenken(schueler.filter((x) => gewaehlt.has(x.id)))
            }}
          >
            <label>
              Münzen
              <input className="lk-feld lk-feld--zahl" type="number" min={1} max={1000} value={geschenk} onChange={(e) => setGeschenk(Number(e.target.value))} required />
            </label>
            <label>
              Nachricht (freiwillig)
              <input className="lk-feld" value={notiz} onChange={(e) => setNotiz(e.target.value)} maxLength={100} placeholder="Super mitgearbeitet heute!" />
            </label>
            <button className="lk-knopf lk-knopf--haupt" disabled={gewaehlt.size === 0}>
              An {gewaehlt.size === 1 ? '1 Ausgewählte:n' : `${gewaehlt.size} Ausgewählte`} geben
            </button>
            <button type="button" className="lk-knopf" onClick={() => schenken(schueler)}>
              An alle geben
            </button>
          </form>
        </Fenster>
      )}

      {fenster === 'hinzufuegen' && (
        <Fenster titel="Schüler:innen hinzufügen" onSchliessen={() => setFenster(null)}>
          <p className="lk-leise">Bitte nur Pseudonyme, keine echten Namen. Wer welches Pseudonym hat, notieren Sie außerhalb der App.</p>
          <div className="lk-reiter" role="group" aria-label="Art der Pseudonyme">
            <button type="button" className="lk-knopf" aria-pressed={modus === 'automatisch'} onClick={() => setModus('automatisch')}>
              Automatisch erzeugen
            </button>
            <button type="button" className="lk-knopf" aria-pressed={modus === 'liste'} onClick={() => setModus('liste')}>
              Eigene Liste
            </button>
          </div>
          {modus === 'automatisch' ? (
            <form
              className="lk-zeile"
              onSubmit={(e) => {
                e.preventDefault()
                setFenster(null)
                void hinzufuegen(erzeugePseudonyme(anzahl, vorhanden))
              }}
            >
              <label>
                Anzahl
                <input className="lk-feld lk-feld--zahl" type="number" min={1} max={40} value={anzahl} onChange={(e) => setAnzahl(Number(e.target.value))} required />
              </label>
              <button className="lk-knopf lk-knopf--haupt">Pseudonyme erzeugen (z. B. Fuchs-07)</button>
            </form>
          ) : (
            <form
              className="lk-formular"
              onSubmit={(e) => {
                e.preventDefault()
                const { neu, doppelt } = pseudonymListeLesen(liste, vorhanden)
                setFenster(null)
                void hinzufuegen(neu, doppelt)
                setListe('')
              }}
            >
              <label>
                Ein Pseudonym pro Zeile
                <textarea className="lk-feld" rows={6} value={liste} onChange={(e) => setListe(e.target.value)} placeholder={'Komet-1\nKomet-2\nKomet-3'} required />
              </label>
              <div>
                <button className="lk-knopf lk-knopf--haupt">Hinzufügen</button>
              </div>
            </form>
          )}
        </Fenster>
      )}
    </>
  )
}

/** Fenster über der Seite (wie „Paket zuteilen“): schließt mit ✕, Esc oder Tippen daneben */
function Fenster({ titel, onSchliessen, children }: { titel: string; onSchliessen: () => void; children: ReactNode }) {
  useEffect(() => {
    const taste = (e: KeyboardEvent) => e.key === 'Escape' && onSchliessen()
    window.addEventListener('keydown', taste)
    return () => window.removeEventListener('keydown', taste)
  }, [onSchliessen])
  return (
    <div className="lk-dialog-hinter" onClick={(e) => e.target === e.currentTarget && onSchliessen()}>
      <div className="lk-dialog" role="dialog" aria-modal="true" aria-label={titel}>
        <div className="lk-dialog__kopf">
          <h2>{titel}</h2>
          <button type="button" className="lk-knopf" onClick={onSchliessen} aria-label="Schließen">
            ✕
          </button>
        </div>
        {children}
      </div>
    </div>
  )
}
