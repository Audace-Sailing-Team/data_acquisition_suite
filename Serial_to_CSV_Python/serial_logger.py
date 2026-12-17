import argparse
import configparser
import csv
import datetime
import sys
import time
from pathlib import Path

try:
    import serial
except ImportError:
    print("Errore: il pacchetto 'pyserial' non è installato. Installalo con: pip install pyserial", file=sys.stderr)
    sys.exit(1)


# Valori predefiniti modificabili direttamente qui se non si usa config.ini o CLI
DEFAULTS = {
    "port": "/dev/ttyUSB0",
    "baudrate": 115200,
    "timeout": 1.0,
    "encoding": "utf-8",
    "delimiter": ",",
    "header": "timestamp,col1,col2,col3",
    "add_timestamp": True,
    "file_path": "dati_seriale.csv",
    "save_interval": 5.0,
    "mode": "append",
}


def parse_bool(value: str | bool) -> bool:
    if isinstance(value, bool):
        return value
    return value.strip().lower() in ("1", "true", "yes", "si", "sì", "on")


def load_config(config_path: Path | None) -> dict:
    cfg = DEFAULTS.copy()
    if config_path is not None:
        if not config_path.exists():
            raise FileNotFoundError(f"File di configurazione non trovato: {config_path}")
        parser = configparser.ConfigParser(interpolation=None)
        parser.read(config_path, encoding="utf-8")

        if "serial" in parser:
            s = parser["serial"]
            cfg["port"] = s.get("port", cfg["port"]).strip()
            cfg["baudrate"] = s.getint("baudrate", fallback=cfg["baudrate"])
            cfg["timeout"] = s.getfloat("timeout", fallback=cfg["timeout"])
            cfg["encoding"] = s.get("encoding", cfg["encoding"]).strip()

        if "csv" in parser:
            c = parser["csv"]
            cfg["delimiter"] = c.get("delimiter", cfg["delimiter"])
            cfg["header"] = c.get("header", cfg["header"]).strip()
            cfg["add_timestamp"] = parse_bool(c.get("add_timestamp", str(cfg["add_timestamp"])))

        if "output" in parser:
            o = parser["output"]
            cfg["file_path"] = o.get("file_path", cfg["file_path"]).strip()
            cfg["save_interval"] = o.getfloat("save_interval", fallback=cfg["save_interval"])
            cfg["mode"] = o.get("mode", cfg["mode"]).strip().lower()

    if cfg["save_interval"] <= 0:
        raise ValueError("save_interval deve essere maggiore di 0.")
    if cfg["mode"] not in ("append", "overwrite"):
        raise ValueError("mode deve essere 'append' oppure 'overwrite'.")
    if len(cfg["delimiter"]) != 1:
        raise ValueError("delimiter deve essere un singolo carattere.")

    return cfg


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Legge righe CSV da una porta seriale e le salva periodicamente e a fine acquisizione."
    )
    parser.add_argument(
        "-c", "--config",
        type=Path,
        default=Path("config.ini"),
        help="Percorso del file di configurazione INI (default: config.ini). Usa '' per ignorarlo."
    )
    parser.add_argument("--port", type=str, help="Porta seriale (sovrascrive config)")
    parser.add_argument("--baudrate", type=int, help="Baud rate (sovrascrive config)")
    parser.add_argument("--timeout", type=float, help="Timeout lettura seriale in secondi")
    parser.add_argument("--encoding", type=str, help="Codifica caratteri (es. utf-8)")
    parser.add_argument("--delimiter", type=str, help="Separatore CSV (1 carattere)")
    parser.add_argument("--header", type=str, help="Riga di intestazione CSV (vuota per omettere)")
    parser.add_argument("--add-timestamp", choices=["true", "false"], help="Aggiunge timestamp ISO all'inizio")
    parser.add_argument("--file", dest="file_path", type=str, help="File CSV di output")
    parser.add_argument("--interval", dest="save_interval", type=float, help="Intervallo di salvataggio in secondi")
    parser.add_argument("--mode", choices=["append", "overwrite"], help="Modalità file: append o overwrite")
    return parser.parse_args()


def merge_cli_overrides(cfg: dict, args: argparse.Namespace) -> dict:
    for key in (
        "port", "baudrate", "timeout", "encoding",
        "delimiter", "header", "file_path", "save_interval", "mode"
    ):
        val = getattr(args, key, None)
        if val is not None:
            cfg[key] = val

    if args.add_timestamp is not None:
        cfg["add_timestamp"] = parse_bool(args.add_timestamp)

    if cfg["save_interval"] <= 0:
        raise ValueError("save_interval deve essere maggiore di 0.")
    if len(cfg["delimiter"]) != 1:
        raise ValueError("delimiter deve essere un singolo carattere.")
    return cfg


def parse_csv_line(line: str, delimiter: str) -> list[str]:
    reader = csv.reader([line], delimiter=delimiter)
    for row in reader:
        return [cell.strip() for cell in row]
    return []


def flush_buffer_to_file(
    buffer: list[list[str]],
    file_path: Path,
    delimiter: str,
    header_fields: list[str] | None,
    first_write_done: bool,
    mode: str,
) -> bool:
    if not buffer and (first_write_done or not header_fields):
        return first_write_done

    file_path.parent.mkdir(parents=True, exist_ok=True)
    open_mode = "w" if (mode == "overwrite" and not first_write_done) else "a"

    file_exists_non_empty = file_path.exists() and file_path.stat().st_size > 0
    write_header = bool(header_fields) and (
        (open_mode == "w") or (open_mode == "a" and not first_write_done and not file_exists_non_empty)
    )

    with file_path.open(open_mode, newline="", encoding="utf-8") as f:
        writer = csv.writer(f, delimiter=delimiter)
        if write_header:
            writer.writerow(header_fields)
        if buffer:
            writer.writerows(buffer)
            buffer.clear()
        f.flush()

    return True


def main() -> int:
    args = parse_args()
    config_arg = str(args.config)
    config_path = None if config_arg == "" else args.config

    try:
        cfg = load_config(config_path)
        cfg = merge_cli_overrides(cfg, args)
    except Exception as exc:
        print(f"Errore di configurazione: {exc}", file=sys.stderr)
        return 1

    header_fields: list[str] | None = None
    if cfg["header"]:
        header_fields = parse_csv_line(cfg["header"], cfg["delimiter"])

    output_file = Path(cfg["file_path"])
    buffer: list[list[str]] = []
    first_write_done = False
    total_rows_saved = 0
    last_save = time.monotonic()

    print(
        f"Connessione a {cfg['port']} @ {cfg['baudrate']} baud | "
        f"Salvataggio ogni {cfg['save_interval']}s su '{output_file}' ({cfg['mode']}). "
        f"Premi Ctrl+C per terminare."
    )

    try:
        with serial.Serial(
            port=cfg["port"],
            baudrate=cfg["baudrate"],
            timeout=cfg["timeout"],
        ) as ser:
            # Scrive subito l'intestazione se previsto, anche prima del primo flush dati
            if header_fields and not first_write_done:
                first_write_done = flush_buffer_to_file(
                    buffer=buffer,
                    file_path=output_file,
                    delimiter=cfg["delimiter"],
                    header_fields=header_fields,
                    first_write_done=first_write_done,
                    mode=cfg["mode"],
                )

            while True:
                raw_line = ser.readline()
                if raw_line:
                    decoded = raw_line.decode(cfg["encoding"], errors="replace").strip()
                    if decoded:
                        row = parse_csv_line(decoded, cfg["delimiter"])
                        if cfg["add_timestamp"]:
                            ts = datetime.datetime.now().isoformat(timespec="milliseconds")
                            row = [ts] + row
                        buffer.append(row)

                now = time.monotonic()
                if (now - last_save) >= cfg["save_interval"]:
                    pending = len(buffer)
                    first_write_done = flush_buffer_to_file(
                        buffer=buffer,
                        file_path=output_file,
                        delimiter=cfg["delimiter"],
                        header_fields=header_fields,
                        first_write_done=first_write_done,
                        mode=cfg["mode"],
                    )
                    total_rows_saved += pending
                    last_save = now
                    print(f"[{datetime.datetime.now().strftime('%H:%M:%S')}] Flush periodico: +{pending} righe (totale salvate: {total_rows_saved})")

    except KeyboardInterrupt:
        print("\nInterruzione richiesta dall'utente (Ctrl+C). Salvataggio finale in corso...")
    except serial.SerialException as exc:
        print(f"\nErrore porta seriale: {exc}", file=sys.stderr)
    finally:
        pending = len(buffer)
        try:
            flush_buffer_to_file(
                buffer=buffer,
                file_path=output_file,
                delimiter=cfg["delimiter"],
                header_fields=header_fields,
                first_write_done=first_write_done,
                mode=cfg["mode"],
            )
            total_rows_saved += pending
            print(f"Salvataggio finale completato: +{pending} righe in '{output_file}' (totale: {total_rows_saved}).")
        except Exception as exc:
            print(f"Errore durante il salvataggio finale: {exc}", file=sys.stderr)
            return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())