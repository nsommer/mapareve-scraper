# mapareve-scraper

Fetches `/locations` data from the [Mapareve external API](https://www.mapareve.es/docs/api/external/v1) and stores each page as raw JSON.

- `fetch-locations.sh` — download pages to `data/` (deps: `curl`).
- `locations-to-csv.sh` — flatten the stored JSON into a CSV (deps: `jq`).

## fetch-locations.sh

```bash
export MAPAREVE_API_KEY=your_key

./fetch-locations.sh                      # single page (page 1, limit 100)
./fetch-locations.sh --limit 100 --page 2 # one specific page
./fetch-locations.sh --all                # all pages until empty
./fetch-locations.sh --resume             # continue a stopped --all run
```

Output goes to `./data/locations/locations_page_NNNN.json`. Only dependency is `curl`.

### Options

| Flag | Description | Default |
|------|-------------|---------|
| `--limit N` | Page size | `100` |
| `--page N` | Page to fetch (start page with `--all`) | `1` |
| `--all` | Paginate until a page returns no data | off |
| `--resume` | Continue from the page after the last one on disk (implies `--all`) | off |
| `--out DIR` | Output directory | `./data/locations` |
| `--wait N` | Minutes to wait before retrying after a `429` | `60` |

### Notes

- Auth is the `x-api-key` header, read from `$MAPAREVE_API_KEY`.
- Pages are written atomically, so a stopped run leaves no partial files and `--resume` picks up cleanly. Keep `--limit` consistent across resumed runs.

## locations-to-csv.sh

Reads the stored JSON in `data/` and dumps **all** Location fields into a wide CSV (fixed column set from the API schema).

```bash
./locations-to-csv.sh                       # ./data/locations -> ./locations.csv
./locations-to-csv.sh --in data --out all.csv
./locations-to-csv.sh --out -               # write to stdout
```

Flattening rules:

- **Nested objects → columns** in dot-notation (e.g. `coordinates.latitude`, `evses.coordinates.longitude`).
- **The `Location → evses → connectors` array chain → rows.** Output grain is **one row per connector**. Locations with no EVSEs, and EVSEs with no connectors, still emit a row (trailing columns blank).
- **Off-chain arrays → one cell** (to avoid meaningless row multiplication): `facilities` and `evses.capabilities` are `;`-joined; `directions`, `evses.directions`, and `opening_times.regular_hours` are emitted as compact JSON.

`null` values become empty fields; booleans and numbers (incl. `false`/`0`) are preserved.

| Flag | Description | Default |
|------|-------------|---------|
| `--in DIR` | Directory of raw `*.json` files (searched recursively) | `./data/locations` |
| `--out FILE` | CSV output path, or `-` for stdout | `./locations.csv` |

Requires `jq`.
