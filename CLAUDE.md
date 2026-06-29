# CLAUDE.md

Scraper for the Mapareve external API (`/locations` etc.).

API docs: https://www.mapareve.es/docs/api/external/v1
(OpenAPI spec: https://www.mapareve.es/api/external/v1/docs/api-docs.json)

## Conventions

- **Bash scripts only.** No other languages or runtimes.
- **Minimal dependencies.** `curl` and POSIX-ish shell tools only — do not introduce `jq`, Python, Node, etc. without asking.
- Auth via the `x-api-key` header, read from the `$MAPAREVE_API_KEY` env var. Never hardcode keys.
- Store API responses as raw, unmodified JSON.
- Keep scripts POSIX-friendly, `set -euo pipefail`, and validate CLI args.
