#!/usr/bin/env bash
#
# locations-to-csv.sh — flatten stored /locations JSON into a CSV.
#
# Reads the raw JSON page files produced by fetch-locations.sh (arrays of
# Location objects) and dumps all available fields into a wide CSV.
#
# Flattening rules:
#   - Nested objects  -> dot-notation columns (e.g. coordinates.latitude).
#   - Nested arrays on the Location -> evse -> connector chain -> rows.
#     Output grain is one row per connector. Locations without evses, and
#     evses without connectors, still emit a row (trailing columns blank).
#   - Off-chain arrays are collapsed into a single cell instead of multiplying
#     rows: facilities and evses.capabilities are ';'-joined; and
#     opening_times.regular_hours is emitted as compact JSON.
#
# Columns are the fixed set derived from the API schema (see HEADER below).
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

Dumps all Location fields; one row per connector (Location -> evse -> connector).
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

# Fixed column order. Must stay in sync with the row array built in jq_filter.
HEADER='"id","country_code","party_id","cpo_name","version","name","address","city","postal_code","region","state","country","coordinates.latitude","coordinates.longitude","parking_type","directions","owner","facilities","time_zone","charging_when_closed","last_updated","opening_times.twentyfourseven","opening_times.regular_hours","evses.id","evses.evse_id","evses.accessibility","evses.capabilities","evses.floor_level","evses.physical_reference","evses.last_static_updated","evses.coordinates.latitude","evses.coordinates.longitude","evses.directions","evses.connectors.id","evses.connectors.standard","evses.connectors.format","evses.connectors.power_type","evses.connectors.max_electric_power","evses.connectors.max_voltage","evses.connectors.max_amperage","evses.connectors.last_static_updated"'

# Each file is a JSON array of Location objects. Explode the
# Location -> evse -> connector chain into rows (left-join semantics: missing
# evses/connectors still yield a row via the [null] sentinel). null values
# render as empty CSV fields; booleans/numbers pass through @csv unchanged.
# row_filter yields one array (row) per output record; callers append the
# final projection (`| @csv` to emit, `| 1` to count).
row_filter='
  # Collapse an off-chain array into one cell: "" when empty, else compact JSON.
  def arr2cell: (. // []) | if length == 0 then "" else tojson end;
  .[]
  | . as $loc
  | (if ($loc.evses | type) == "array" then $loc.evses else [] end) as $evsesArr
  | (if ($evsesArr | length) == 0 then [null] else $evsesArr end)[]
  | . as $evse
  | (if ($evse != null and ($evse.connectors | type) == "array") then $evse.connectors else [] end) as $connsArr
  | (if ($connsArr | length) == 0 then [null] else $connsArr end)[]
  | . as $conn
  | [
      $loc.id, $loc.country_code, $loc.party_id, $loc.cpo_name, $loc.version,
      $loc.name, $loc.address, $loc.city, $loc.postal_code, $loc.region,
      $loc.state, $loc.country,
      $loc.coordinates.latitude, $loc.coordinates.longitude,
      $loc.parking_type,
      ($loc.directions | arr2cell),
      $loc.owner,
      ($loc.facilities // [] | join(";")),
      $loc.time_zone, $loc.charging_when_closed, $loc.last_updated,
      $loc.opening_times.twentyfourseven,
      ($loc.opening_times.regular_hours | arr2cell),

      $evse.id, $evse.evse_id, $evse.accessibility,
      ($evse.capabilities // [] | join(";")),
      $evse.floor_level, $evse.physical_reference, $evse.last_static_updated,
      $evse.coordinates.latitude, $evse.coordinates.longitude,
      ($evse.directions | arr2cell),

      $conn.id, $conn.standard, $conn.format, $conn.power_type,
      $conn.max_electric_power, $conn.max_voltage, $conn.max_amperage,
      $conn.last_static_updated
    ]
'

write() {
  printf '%s\n' "$HEADER"
  jq -r "$row_filter | @csv" "${files[@]}"
}

if [ "$OUT_FILE" = "-" ]; then
  write
else
  tmp="$OUT_FILE.part"
  trap 'rm -f "$tmp"' EXIT
  write > "$tmp"
  mv -f "$tmp" "$OUT_FILE"
  trap - EXIT
  # Count records via jq (one token per row) so embedded newlines in field
  # values can't inflate the tally the way `wc -l` would.
  rows="$(jq -r "$row_filter | 1" "${files[@]}" | wc -l | tr -d ' ')"
  echo "Wrote $rows row(s) from ${#files[@]} file(s) to $OUT_FILE" >&2
fi
