# Serial CSV Logger

Script Python per leggere righe di dati in formato CSV da una porta seriale (`pyserial`) e salvarle su file **periodicamente** (a intervalli configurabili) oltre che **al termine dell'acquisizione** (inclusa l'interruzione tramite `Ctrl+C` o la chiusura per errore seriale).

## Funzionamento del programma

1. **Caricamento configurazione**:
   - Legge innanzitutto i valori predefiniti definiti in `DEFAULTS` dentro `serial_logger.py`.
   - Se presente e non disabilitato, carica il file di configurazione `config.ini` (formato INI standard).
   - Applica eventuali parametri passati da riga di comando all'avvio, che sovrascrivono sia `DEFAULTS` sia `config.ini`.
2. **Lettura seriale e parsing CSV**:
   - Apre la porta seriale con `port`, `baudrate` e `timeout`.
   - Legge riga per riga (`readline()`), decodifica secondo `encoding` e divide i campi usando `csv.reader` con il `delimiter` impostato.
   - Se `add_timestamp` è attivo, antepone un timestamp locale in formato ISO 8601 (con millisecondi) a ogni riga acquisita.
3. **Buffering e salvataggio**:
   - Le righe lette vengono accumulate in memoria in un buffer.
   - Ogni `save_interval` secondi il buffer viene svuotato su disco (`flush()`), riducendo le scritture su file rispetto al salvataggio riga-per-riga.
   - Nel blocco `finally`, all'uscita dal programma (`Ctrl+C`, fine o disconnessione), viene eseguito un **salvataggio finale** di tutte le righe residue ancora in memoria.

---

## Formato delle impostazioni del file di configurazione (`config.ini`)

Il file è suddiviso in tre sezioni:

### Sezione `[serial]`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `port` | stringa | `/dev/ttyUSB0` o `COM3` | Nome/percorso della porta seriale. |
| `baudrate` | intero | `115200` | Velocità di trasmissione in bit/s (es. `9600`, `19200`, `115200`). |
| `timeout` | float | `1.0` | Timeout di lettura su `readline()` in secondi. |
| `encoding` | stringa | `utf-8` | Codifica usata per decodificare i byte ricevuti (es. `utf-8`, `ascii`, `latin-1`). |

### Sezione `[csv]`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `delimiter` | carattere singolo | `,` | Separatore di campo CSV (es. `,` o `;`). Deve essere un solo carattere. |
| `header` | stringa | `timestamp,temp,umidita` | Intestazione da scrivere all'inizio del file se nuovo/vuoto. Se vuoto, non scrive intestazione. |
| `add_timestamp` | booleano | `true` / `false` | Se `true`, aggiunge il timestamp ISO 8601 come prima colonna di ogni riga. |

### Sezione `[output]`
| Chiave | Tipo | Esempio | Descrizione |
| :--- | :--- | :--- | :--- |
| `file_path` | stringa | `dati_seriale.csv` | Percorso del file CSV di output (le cartelle intermedie vengono create se mancanti). |
| `save_interval` | float (> 0) | `5.0` | Intervallo in secondi tra un salvataggio periodico e il successivo. |
| `mode` | stringa | `append` / `overwrite` | `append` aggiunge in coda al file esistente; `overwrite` sovrascrive il file all'avvio della sessione. |

---

## Procedura di utilizzo

### 1. Installazione dipendenze
Assicurati di avere Python 3.10+ e installa `pyserial`:

```bash
pip install pyserial