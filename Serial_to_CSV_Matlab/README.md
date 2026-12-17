# Serial CSV Logger & Real-Time Plotter (MATLAB)

Script MATLAB per acquisire dati CSV da una porta seriale (`serialport`), visualizzarli in **grafici in tempo reale** con numero di riquadri e canali configurabili, e salvarli su file CSV **periodicamente** oltre che **al termine dell'acquisizione**.

## Funzionamento del programma

1. **Caricamento configurazione**:
   - Parte dai valori predefiniti in `getDefaultConfig()`.
   - Se presente il file JSON (predefinito `config.json`), ne decodifica i campi tramite `jsondecode` e sovrascrive i predefiniti.
   - Applica infine eventuali parametri passati tramite la struct `overrideCfg` all'avvio.
2. **Lettura seriale e parsing CSV**:
   - Apre la porta seriale con `serialport` usando `port`, `baudrate`, `timeout` e `terminator`.
   - Legge le righe con `readline()`, separa i campi secondo `delimiter` e, se `addTimestamp` è `true`, antepone il timestamp locale (`yyyy-MM-dd'T'HH:mm:ss.SSS`).
3. **Grafici in tempo reale**:
   - Crea una figura con `tiledlayout(nPlots, 1)` in base all'array `plot.plots`.
   - Su ciascun grafico istanzia un `animatedline` per ogni canale indicato in `channels`, permettendo di sovrapporre più serie sullo stesso riquadro o separarle su riquadri distinti.
   - Converte i campi numerici (`str2double`) per il tracciamento e aggiorna la vista a intervalli controllati da `refreshInterval` e `maxPoints`.
4. **Buffering e salvataggio periodico + finale**:
   - Le righe vengono accumulate in memoria in `state.buffer`.
   - Ogni `saveInterval` secondi vengono scritte su file CSV.
   - All'uscita dal programma (`Ctrl+C`, chiusura della finestra grafici o errore) `onCleanup` esegue il **salvataggio finale** delle righe residue.

---

## Formato delle impostazioni (`config.json`)

Il file JSON è organizzato in quattro sezioni:

### `serial`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `port` | stringa | `"/dev/ttyUSB0"` o `"COM3"` | Porta seriale da aprire. |
| `baudrate` | intero | `115200` | Velocità di trasmissione in baud. |
| `timeout` | numero (float) | `1.0` | Timeout di lettura su `readline()` in secondi. |
| `terminator` | stringa | `"LF"` | Terminatore di riga seriale (`"LF"`, `"CR"`, `"CRLF"`). |
| `encoding` | stringa | `"UTF-8"` | Codifica caratteri indicata in configurazione. |

### `csv`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `delimiter` | stringa (1 char) | `","` | Separatore CSV (es. `","` o `";"`). |
| `header` | stringa | `"timestamp,ch1,ch2,ch3"` | Intestazione iniziale se il file è nuovo/vuoto; stringa vuota `""` per ometterla. |
| `addTimestamp` | booleano | `true` / `false` | Se `true`, aggiunge il timestamp come prima colonna del CSV salvato. |

### `output`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `filePath` | stringa | `"dati_seriale_matlab.csv"` | Percorso del file CSV di destinazione (crea le cartelle se mancanti). |
| `saveInterval` | numero (> 0) | `5.0` | Intervallo in secondi tra i salvataggi periodici. |
| `mode` | stringa | `"append"` / `"overwrite"` | `"append"` accoda al file esistente; `"overwrite"` sovrascrive all'avvio. |

### `plot`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `enabled` | booleano | `true` / `false` | Abilita o disabilita la finestra dei grafici real-time. |
| `xAxisMode` | stringa | `"sample"` / `"elapsed"` | Asse X: `"sample"` (numero campione) o `"elapsed"` (secondi trascorsi). |
| `maxPoints` | intero | `500` | Numero massimo di punti visualizzati nella finestra scorrevole di ciascun grafico. |
| `refreshInterval` | numero (> 0) | `0.05` | Intervallo minimo in secondi tra aggiornamenti grafici. |
| `plots` | array di oggetti | vedi sotto | Definisce numero di grafici e canali mostrati in ciascuno. |

Ogni elemento di `plot.plots` supporta:
- `title` (stringa): titolo del riquadro.
- `channels` (array di interi >= 1): indici delle **colonne dati** ricevute dalla seriale da tracciare nello stesso grafico (es. `[1, 2]` mostra canale 1 e canale 2 insieme; `[3]` mostra solo il canale 3).
- `yLabel` (stringa): etichetta dell'asse Y.
- `legend` (array di stringhe): etichette della legenda (stessa lunghezza di `channels`).

---

## Procedura di utilizzo

### 1. Requisiti
- MATLAB R2019b o successivo con supporto `serialport` (Instrument Control Toolbox o supporto `serialport` nativo nelle versioni recenti).

### 2. Configurazione
Modifica `config.json` per impostare porta, baud rate, intervallo di salvataggio, numero di grafici e canali da visualizzare.

### 3. Avvio standard
Nel Command Window di MATLAB, posizionati nella cartella del progetto ed esegui:

```matlab
serial_csv_logger()