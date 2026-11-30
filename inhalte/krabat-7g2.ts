// Satzbau-Übungen zu „Krabat“ (nur erstes Lehrjahr) für die Klasse 7G2, Vorgabe von Jazz (2026-11-30).
// Je Übung ein Satz pro Runde. Format „Reihenfolge“: jedes Wort ist ein eigenes Kärtchen, das Komma auch
// (Lernziel: Wo steht das Komma?). Der Punkt hängt am letzten Wort und erscheint erst, wenn der Satz richtig liegt.
// „auch“ = weitere richtige Reihenfolgen. Sie müssen genau dieselben Kärtchen haben (gleich viele Kommas).
// Erzeugen und einspielen: scripts/krabat-7g2-sql.ts
export type Satz = { satz: string; auch?: string[] }
export type Uebung = { kurz: string; titel: string; stufe: 1 | 2 | 3; hinweis: string; kompetenzen: string[]; monster: string; saetze: Satz[] }

export const KLASSE = '7G2'
export const PAKET_TITEL = 'Krabat: Satzbau (erstes Lehrjahr)'
export const ANWEISUNG = 'Bring die Wörter in die richtige Reihenfolge.'

const ZEIT = ['Verben und Zeitformen']
const SAETZE = ['Haupt- und Nebensatz', 'Komma zwischen Sätzen']

export const UEBUNGEN: Uebung[] = [
  {
    kurz: 'plusquamperfekt',
    titel: 'Krabat: Plusquamperfekt',
    stufe: 2,
    monster: 'kein',
    kompetenzen: ZEIT,
    hinweis:
      'Was ist zuerst passiert? Das steht im Plusquamperfekt (hatte/war + Partizip II). hatte oder war steht an zweiter Stelle, das Partizip am Ende.',
    saetze: [
      { satz: 'Krabat hatte dreimal von elf Raben geträumt.', auch: ['Dreimal hatte Krabat von elf Raben geträumt.'] },
      { satz: 'Vorher war Krabat mit zwei Jungen durch die Dörfer gezogen.', auch: ['Krabat war vorher mit zwei Jungen durch die Dörfer gezogen.'] },
      { satz: 'Am Abend war Juro schon früh eingeschlafen.', auch: ['Juro war am Abend schon früh eingeschlafen.'] },
      { satz: 'Nachdem Krabat das Korn gemahlen hatte , ging er schlafen.' },
      { satz: 'Als der Meister zurückkam , hatten die Burschen alles erledigt.' },
      { satz: 'Tonda war schon lange in der Mühle gewesen , als Krabat kam.' },
      { satz: 'Nachdem die Raben auf die Stange geflogen waren , begann der Unterricht.' },
      { satz: 'Krabat wusste nicht , wer die Tür geöffnet hatte.' },
    ],
  },
  {
    kurz: 'satzreihe',
    titel: 'Krabat: Satzreihe',
    stufe: 2,
    monster: 'kein',
    kompetenzen: SAETZE,
    hinweis:
      'Zwei Hauptsätze: In jedem steht das gebeugte Verb an zweiter Stelle. Vor aber, denn, doch, sondern steht immer ein Komma.',
    saetze: [
      { satz: 'Die Mühle stand still , denn es war Feiertag.' },
      { satz: 'Krabat wollte Tonda helfen , aber er fand keinen Weg.' },
      { satz: 'Lyschko arbeitete nicht , sondern er spionierte den anderen nach.' },
      { satz: 'Der Meister lachte laut , doch seine Augen blieben kalt.', auch: ['Laut lachte der Meister , doch seine Augen blieben kalt.'] },
      { satz: 'Die Burschen schliefen , nur Lyschko war noch wach.' },
      { satz: 'Krabat lief davon , doch am Abend stand er wieder vor der Mühle.' },
    ],
  },
  {
    kurz: 'satzgefuege',
    titel: 'Krabat: Satzgefüge',
    stufe: 3,
    monster: 'kein',
    kompetenzen: [...SAETZE, 'Nebensatzarten'],
    hinweis:
      'Im Nebensatz steht das gebeugte Verb am Ende. Steht der Nebensatz vorn, kommt das Verb des Hauptsatzes direkt nach dem Komma.',
    saetze: [
      { satz: 'Krabat blieb in der Mühle , obwohl er Angst hatte.' },
      { satz: 'Obwohl er Angst hatte , blieb Krabat in der Mühle.' },
      { satz: 'Krabat schuftete bis in die Nacht , weil der Meister es befahl.' },
      { satz: 'Weil der Meister es befahl , schuftete Krabat bis in die Nacht.' },
      { satz: 'Die Raben flogen auf , als die Tür knarrte.' },
      { satz: 'Krabat merkte , dass Tonda ihm heimlich half.' },
      // „Als alle schliefen , ging Krabat leise hinaus.“ hat ein Komma weniger, geht darum nicht als zweite Lösung
      { satz: 'Krabat ging , als alle schliefen , leise hinaus.' },
      // „Weil der Mond voll war , mussten die Burschen die ganze Nacht arbeiten.“ ebenso (ein Komma weniger)
      { satz: 'Die Burschen mussten , weil der Mond voll war , die ganze Nacht arbeiten.' },
    ],
  },
  {
    kurz: 'gemischt',
    titel: 'Krabat: Bonusrunde (alles gemischt)',
    stufe: 3,
    monster: 'kein',
    kompetenzen: [...ZEIT, ...SAETZE, 'Nebensatzarten'],
    hinweis: 'Hier kommt alles zusammen: Plusquamperfekt, Satzreihe und Satzgefüge. Achte auf die Kommas.',
    saetze: [
      { satz: 'Nachdem Tonda gestorben war , fühlte sich Krabat sehr allein.', auch: ['Nachdem Tonda gestorben war , fühlte Krabat sich sehr allein.'] },
      { satz: 'Krabat lief ins Dorf , sobald es dunkel wurde.' },
      // „Die Kantorka sang und Krabat hörte ihr zu.“ (ohne Komma) geht nicht als zweite Lösung: ein Kärtchen weniger
      { satz: 'Die Kantorka sang , und Krabat hörte ihr zu.' },
      { satz: 'Weil Tonda ihm geholfen hatte , schaffte Krabat die Arbeit.' },
      { satz: 'Krabat hatte große Angst , denn der Meister war sehr mächtig.' },
      { satz: 'Als Krabat zur Mühle kam , hatte der Meister schon auf ihn gewartet.' },
    ],
  },
]
