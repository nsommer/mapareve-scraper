#!/usr/bin/env bash
#
# locations-to-csv.sh — flatten stored /locations JSON into a CSV.
#
# Reads the raw JSON page files produced by fetch-locations.sh (arrays of
# Location objects) and emits one row per EVSE with the columns:
#
#   name, country, city, evses.id
#
# A location with no EVSEs still produces one row (empty evses.id).
#
# Dependencies: jq.
#
# Usage:
#   ./locations-to-csv.sh [--in DIR] [--out FILE]
#   ./locations-to-csv.sh --out -            # write CSV to stdout
#
set -euo pipefail

IN_DIR="./data/locations"
OUT_FILE="./locations.csv"

usage() {
  cat <<EOF
Usage: $0 [--in DIR] [--out FILE]

  --in  DIR   Directory holding the raw *.json location files. Default: $IN_DIR
  --out FILE  CSV output path, or '-' for stdout. Default: $OUT_FILE

Columns: name, country, city, evses.id  (one row per EVSE).
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --in)  IN_DIR="$2"; shift 2 ;;
    --out) OUT_FILE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

command -v jq >/dev/null 2>&1 || { echo "Error: jq is required but not installed." >&2; exit 1; }
[ -d "$IN_DIR" ] || { echo "Error: input dir '$IN_DIR' not found." >&2; exit 1; }

# Collect all JSON files under IN_DIR (recursively, sorted for stable output).
files=()
while IFS= read -r f; do files+=("$f"); done < <(find "$IN_DIR" -type f -name '*.json' | sort)
[ "${#files[@]}" -gt 0 ] || { echo "Error: no *.json files found under '$IN_DIR'." >&2; exit 1; }

# Each file is a JSON array of Location objects. Explode evses into rows.
jq_filter='
  .[]
  | {name: (.name // ""), country: (.country // ""), city: (.city // "")} as $loc
  | (if (.evses | type) == "array" then .evses else [] end) as $evses
  | if ($evses | length) == 0
    then [$loc.name, $loc.country, $loc.city, ""]
    else $evses[] | [$loc.name, $loc.country, $loc.city, (.id // "")]
    end
  | @csv
'

write() {
  printf '%s\n' '"name","country","city","evses.id"'
  jq -r "$jq_filter" "${files[@]}"
}

if [ "$OUT_FILE" = "-" ]; then
  write
else
  tmp="$OUT_FILE.part"
  trap 'rm -f "$tmp"' EXIT
  write > "$tmp"
  mv -f "$tmp" "$OUT_FILE"
  trap - EXIT
  rows="$(( $(wc -l < "$OUT_FILE") - 1 ))"
  echo "Wrote $rows row(s) from ${#files[@]} file(s) to $OUT_FILE" >&2
fi
