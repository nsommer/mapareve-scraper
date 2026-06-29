#!/usr/bin/env bash
#
# fetch-locations.sh — fetch /locations data from the Mapareve external API.
#
# API:  GET https://www.mapareve.es/api/external/v1/locations
# Auth: x-api-key header
# Docs: https://www.mapareve.es/docs/api/external/v1#/cpos/getCpos
#
# The endpoint returns a JSON array of Location objects, paginated via
# `page` + `limit` query params. By default this fetches a single page.
# Pass --all to walk pages (starting at --page) until one comes back empty.
#
# Dependency: curl only.
#
# Usage:
#   MAPAREVE_API_KEY=... ./fetch-locations.sh [--limit N] [--page N] [--all] [--out DIR]
#   MAPAREVE_API_KEY=... ./fetch-locations.sh --all --resume   # continue a stopped run
#   MAPAREVE_API_KEY=... ./fetch-locations.sh 100 1            # positional: limit page
#
set -euo pipefail

BASE_URL="https://www.mapareve.es/api/external/v1"
API_KEY_ENV="MAPAREVE_API_KEY"

# Defaults
LIMIT=100          # page size (API `limit` query param)
PAGE=1             # page to fetch / starting page when --all (API `page` param)
ALL=0              # 0 = single page, 1 = paginate through all pages
RESUME=0           # 1 = continue from the page after the last one on disk
OUT_DIR="./data/locations"
WAIT_MINUTES=60    # minutes to wait after a 429 (no Retry-After header is sent)

usage() {
  cat <<EOF
Usage: $0 [--limit N] [--page N] [--all] [--out DIR]
       $0 [LIMIT] [PAGE] [--all]

  --limit N   Page size (items per request, API 'limit' param). Default: $LIMIT
  --page  N   Page to fetch, or starting page with --all (API 'page' param). Default: $PAGE
  --all       Paginate from --page until a page returns no data.
  --resume    Continue from the page after the last one already in --out
              (overrides --page when matching files exist). Implies --all.
  --out   DIR Output directory. Default: $OUT_DIR
  --wait  N   Minutes to wait before retrying after a 429. Default: $WAIT_MINUTES

Requires the API key in the \$$API_KEY_ENV environment variable.
EOF
}

# --- Parse args (supports both flags and positional "limit page") -------------
positional=()
while [ $# -gt 0 ]; do
  case "$1" in
    --limit) LIMIT="$2"; shift 2 ;;
    --page)  PAGE="$2";  shift 2 ;;
    --out)   OUT_DIR="$2"; shift 2 ;;
    --wait)  WAIT_MINUTES="$2"; shift 2 ;;
    --all)   ALL=1; shift ;;
    --resume) RESUME=1; ALL=1; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) echo "Unknown option: $1" >&2; usage; exit 2 ;;
    *)  positional+=("$1"); shift ;;
  esac
done
[ "${#positional[@]}" -ge 1 ] && LIMIT="${positional[0]}"
[ "${#positional[@]}" -ge 2 ] && PAGE="${positional[1]}"

# --- Validate -----------------------------------------------------------------
API_KEY="${!API_KEY_ENV:-}"
if [ -z "$API_KEY" ]; then
  echo "Error: \$$API_KEY_ENV is not set." >&2
  exit 1
fi
case "$LIMIT" in (*[!0-9]*|'') echo "Error: --limit must be a positive integer." >&2; exit 2;; esac
case "$PAGE"  in (*[!0-9]*|'') echo "Error: --page must be a positive integer."  >&2; exit 2;; esac
case "$WAIT_MINUTES" in (*[!0-9]*|'') echo "Error: --wait must be a non-negative integer (minutes)." >&2; exit 2;; esac

mkdir -p "$OUT_DIR"

# Clean up the in-progress partial file on any exit (incl. Ctrl-C).
TMP_FILE=""
trap '[ -n "$TMP_FILE" ] && rm -f "$TMP_FILE"' EXIT

# --- Fetch one page (handles 429 retry); writes atomically; sets LAST_CODE ----
fetch_page() {
  local page="$1" out_file="$2"
  TMP_FILE="$out_file.part"
  while :; do
    LAST_CODE="$(
      curl -sS -G "$BASE_URL/locations" \
        --data-urlencode "page=$page" \
        --data-urlencode "limit=$LIMIT" \
        -H "x-api-key: $API_KEY" \
        -H "Accept: application/json" \
        -o "$TMP_FILE" \
        -w '%{http_code}'
    )"
    if [ "$LAST_CODE" = "429" ]; then
      echo "Hit rate limit (HTTP 429) on page $page. Retrying in $WAIT_MINUTES minutes..."
      sleep "$((WAIT_MINUTES * 60))"
      continue
    fi
    break
  done
}

# --- Resume: start from the page after the highest one already on disk --------
page="$PAGE"
if [ "$RESUME" -eq 1 ]; then
  last="$(ls "$OUT_DIR"/locations_page_*.json 2>/dev/null \
            | sed -E 's/.*locations_page_0*([0-9]+)\.json/\1/' \
            | sort -n | tail -1)"
  if [ -n "$last" ]; then
    page=$((last + 1))
    echo "Resuming: $last page(s) on disk, continuing from page $page" >&2
  else
    echo "Resume requested but no existing pages found; starting at page $page" >&2
  fi
fi

echo "Fetching /locations  (limit=$LIMIT, page=$page, all=$ALL)" >&2
echo "Output dir: $OUT_DIR" >&2

# --- Run ----------------------------------------------------------------------
total_files=0
while :; do
  out_file="$(printf '%s/locations_page_%04d.json' "$OUT_DIR" "$page")"
  fetch_page "$page" "$out_file"

  if [ "$LAST_CODE" != "200" ]; then
    echo "Error: page $page returned HTTP $LAST_CODE" >&2
    echo "Response body:" >&2
    cat "$TMP_FILE" >&2 || true
    rm -f "$TMP_FILE"
    exit 1
  fi

  # Empty array => no data on this page.
  body_trimmed="$(tr -d '[:space:]' < "$TMP_FILE")"
  if [ "$body_trimmed" = "[]" ]; then
    rm -f "$TMP_FILE"
    echo "Page $page is empty — done." >&2
    break
  fi

  # Complete response: commit it atomically.
  mv -f "$TMP_FILE" "$out_file"
  TMP_FILE=""

  total_files=$((total_files + 1))
  echo "Saved page $page -> $out_file" >&2

  [ "$ALL" -eq 1 ] || break    # single-page mode: stop after one page
  page=$((page + 1))
done

echo "Done. Saved $total_files page file(s) to $OUT_DIR" >&2
