# Shifter

Visualizzatore di immagini e clip video nativo per macOS, leggero, velocissimo e senza dipendenze esterne. Ispirato al classico Visualizzatore Foto di Windows: apri un file dal Finder e scorri istantaneamente tutta la cartella.

## Funzionalità principali

- **Navigazione immediata della cartella**: apri una foto dal Finder e sfoglia automaticamente tutti i media nella stessa cartella con ordinamento naturale (identico al Finder).
- **Sincronizzazione live col Finder**: se elimini, aggiungi o rinomini file direttamente nel Finder, Shifter aggiorna la galleria in tempo reale.
- **Zero dipendenze esterne**: scritto interamente in Swift + AppKit / ImageIO / AVKit nativi macOS, con pre-caricamento in background delle immagini adiacenti.
- **Formati supportati**: JPG, PNG, HEIC/HEIF, WebP, GIF animate (anche WebP/APNG animati), TIFF, BMP, ICO, AVIF, RAW (DNG, CR2, CR3, NEF, ARW, ecc.), SVG e brevi clip video (MP4, MOV, M4V).
- **Barra controlli classica**: barra inferiore fissa con zoom, precedente/successiva, presentazione/riproduzione, rotazione 90° sinistra/destra, ribaltamento, barra miniature, info, mostra nel Finder, copia e Cestino.
- **Eliminazione sicura con Annulla**: `⌫` o `⌘⌫` sposta nel Cestino di macOS e passa subito alla foto successiva; `⌘Z` ripristina immediatamente il file dal Cestino.
- **Barra miniature (filmstrip)**: attivabile in basso con `T` per saltare rapidamente tra centinaia di foto.
- **Presentazione (Slideshow)**: avvio/pausa con `S` (o `Spazio` sulle foto), con intervallo regolabile dal menu (`2s`, `3s`, `5s`, `10s`).

## Scorciatoie da tastiera

| Tasto | Azione |
| --- | --- |
| `←` / `→` (oppure `A` / `D`) | Immagine precedente / successiva |
| `Home` / `End` | Prima / ultima immagine |
| `F` / `Invio` / Doppio click | Attiva/disattiva tutto schermo |
| `Esc` | Ferma presentazione o esci da tutto schermo |
| `+` / `-` / Rotella mouse / Pinch | Zoom avanti / indietro |
| `0` / `1` | Adatta alla finestra / Dimensioni reali (100%) |
| `R` / `L` (oppure `⌘]` / `⌘[`) | Ruota 90° a destra / sinistra |
| `H` / `V` | Capovolgi orizzontalmente / verticalmente |
| `⌘S` | Salva rotazione/ribaltamento su disco |
| `T` | Mostra/nascondi barra miniature |
| `I` | Cambia overlay informazioni (compatto / EXIF / nascosto) |
| `Tab` | Nascondi/mostra barre UI (modalità zen) |
| `S` / `Spazio` | Avvia/ferma presentazione (o play/pausa su video) |
| `M` | Muta/attiva audio video |
| `⌫` / `⌘⌫` | Sposta nel Cestino |
| `⌘Z` | Ripristina ultimo file dal Cestino |
| `⌘R` | Mostra file nel Finder |
| `⌘C` | Copia immagine negli appunti |
| `⌘O` | Apri immagine, video o cartella |

## Build e installazione

Richiede solo i macOS Command Line Tools (`swift`).

```bash
# Crea il bundle dist/Shifter.app
make app

# Oppure compila e installa direttamente in /Applications/Shifter.app
make install
```

Puoi trascinare `dist/Shifter.app` nella cartella **Applicazioni** del Mac per averla nel Launchpad / Libreria App.

### Impostare Shifter come visualizzatore predefinito nel Finder

1. Seleziona un'immagine nel Finder (es. `.jpg` o `.png`) e premi `⌘I` (*Ottieni informazioni*).
2. Nella sezione **Apri con**, scegli **Shifter.app**.
3. Clicca su **Modifica tutto…** per aprire sempre quel formato con Shifter.
