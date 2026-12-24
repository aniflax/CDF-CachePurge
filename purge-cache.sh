#!/usr/bin/env bash
#
# Universal Cloudflare cache purger — drop into ANY project and it works.
#
# Run after any deploy that changes HTML or /public assets (or standalone
# whenever the edge is serving stale content). Reads secrets from .deploy.env
# (gitignored — never commit it).
#
# Per-project setup — create .deploy.env next to this script with either:
#
#   CF_API_TOKEN=your_token            (required — needs Cache Purge permission)
#   CF_ZONE_ID=your_zone_id            (option A — set this if you know it)
#   CF_ZONE=example.com                (option B — OR set the domain; the
#                                        script looks up the zone ID itself)
#
set -euo pipefail

VERSION="1.1.0"

usage() {
  cat <<'EOF'
Purge the Cloudflare edge cache for a zone.

Usage:
  purge-cache.sh [options]

Options:
  --all                 Purge everything (default when no flags are given)
  --url <url>           Purge a specific URL (repeatable)
  --prefix <prefix>     Purge URLs matching a cache prefix (repeatable)
  --tag <tag>           Purge by cache tag (repeatable)
  --dry-run             Print the API endpoint and JSON payload without calling Cloudflare
  -h, --help            Show this help and exit
  -v, --version         Show version and exit

Configuration (.deploy.env next to this script, or exported environment):
  CF_API_TOKEN          Required. Cloudflare API token with Cache Purge permission.
  CF_ZONE_ID            Preferred. Zone ID (fast path, no lookup call).
  CF_ZONE               Domain name (e.g. example.com) used to look up the zone ID
                        when CF_ZONE_ID is unset.

Examples:
  ./purge-cache.sh
  ./purge-cache.sh --all --dry-run
  ./purge-cache.sh --url https://example.com/ --url https://example.com/about
  ./purge-cache.sh --prefix https://example.com/assets/
  ./purge-cache.sh --tag homepage

Notes:
  - Only one purge type may be used per run: --all, --url, --prefix, or --tag.
  - --dry-run validates configuration but never calls the Cloudflare API.
  - The API token is never printed.

Exit codes:
  0  Success
  1  API, network, or runtime error
  2  Usage or configuration error
EOF
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

usage_error() {
  printf 'Error: %s\n\n' "$*" >&2
  usage >&2
  exit 2
}

require_curl() {
  if ! command -v curl >/dev/null 2>&1; then
    die "curl is required but was not found on PATH."
  fi
}

json_escape() {
  printf '%s' "$1" \
    | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' \
    | awk 'BEGIN { ORS = "" } { if (NR > 1) printf "\\n"; printf "%s", $0 }'
}

success_true() {
  local normalized
  normalized="${1//$'\n'/ }"
  normalized="${normalized//$'\r'/ }"
  grep -Eq '"success"[[:space:]]*:[[:space:]]*true([[:space:]]*[,}]|$)' <<< "$normalized"
}

print_api_error() {
  local action="$1"
  local http_code="$2"
  local body="$3"
  printf 'Error: Cloudflare API %s failed (HTTP %s).\n' "$action" "$http_code" >&2
  if [ -n "$body" ]; then
    printf 'Response: %s\n' "$body" >&2
  fi
}

resolve_zone_id() {
  local zone_name raw_response http_code body zone_id
  zone_name="$1"
  if ! raw_response=$(curl -sS -w '\n%{http_code}' \
    -H "Authorization: Bearer ${CF_API_TOKEN}" \
    "https://api.cloudflare.com/client/v4/zones?name=${zone_name}"); then
    printf 'Error: could not reach the Cloudflare API to look up zone "%s".\n' "$zone_name" >&2
    return 1
  fi

  http_code=${raw_response##*$'\n'}
  body=${raw_response%$'\n'*}

  case "$http_code" in
    2??) ;;
    *)
      print_api_error "zone lookup" "$http_code" "$body"
      return 1
      ;;
  esac

  if ! success_true "$body"; then
    print_api_error "zone lookup" "$http_code" "$body"
    return 1
  fi

  zone_id=$(printf '%s' "$body" \
    | grep -oE '"id"[[:space:]]*:[[:space:]]*"[0-9a-fA-F]+"' \
    | head -n 1 \
    | sed -E 's/.*"([0-9a-fA-F]+)"$/\1/' || true)

  if [ -z "$zone_id" ]; then
    printf 'Error: could not find a Cloudflare zone ID for CF_ZONE="%s".\n' "$zone_name" >&2
    printf 'Check that CF_ZONE is the domain managed by your Cloudflare account.\n' >&2
    return 1
  fi

  printf '%s' "$zone_id"
}

ALL=0
DRY_RUN=0
URLS=()
PREFIXES=()
TAGS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --all)
      ALL=1
      shift
      ;;
    --url)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        usage_error "--url requires a value"
      fi
      case "$2" in
        --*) usage_error "--url requires a value" ;;
      esac
      URLS+=("$2")
      shift 2
      ;;
    --url=*)
      value=${1#--url=}
      if [ -z "$value" ]; then
        usage_error "--url requires a non-empty value"
      fi
      URLS+=("$value")
      shift
      ;;
    --prefix)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        usage_error "--prefix requires a value"
      fi
      case "$2" in
        --*) usage_error "--prefix requires a value" ;;
      esac
      PREFIXES+=("$2")
      shift 2
      ;;
    --prefix=*)
      value=${1#--prefix=}
      if [ -z "$value" ]; then
        usage_error "--prefix requires a non-empty value"
      fi
      PREFIXES+=("$value")
      shift
      ;;
    --tag)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        usage_error "--tag requires a value"
      fi
      case "$2" in
        --*) usage_error "--tag requires a value" ;;
      esac
      TAGS+=("$2")
      shift 2
      ;;
    --tag=*)
      value=${1#--tag=}
      if [ -z "$value" ]; then
        usage_error "--tag requires a non-empty value"
      fi
      TAGS+=("$value")
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -v|--version)
      printf 'purge-cache.sh %s\n' "$VERSION"
      exit 0
      ;;
    --)
      shift
      if [ $# -gt 0 ]; then
        usage_error "unexpected argument: $1"
      fi
      ;;
    -*)
      usage_error "unknown option: $1"
      ;;
    *)
      usage_error "unexpected argument: $1 (use --url, --prefix, or --tag)"
      ;;
  esac
done

HAS_URLS=0
if [ ${#URLS[@]} -gt 0 ]; then HAS_URLS=1; fi
HAS_PREFIXES=0
if [ ${#PREFIXES[@]} -gt 0 ]; then HAS_PREFIXES=1; fi
HAS_TAGS=0
if [ ${#TAGS[@]} -gt 0 ]; then HAS_TAGS=1; fi
SELECTIVE=$((HAS_URLS + HAS_PREFIXES + HAS_TAGS))

if [ "$ALL" -eq 1 ] && [ "$SELECTIVE" -gt 0 ]; then
  usage_error "--all cannot be combined with --url, --prefix, or --tag"
fi
if [ "$SELECTIVE" -gt 1 ]; then
  usage_error "combine only one purge type per run: --url, --prefix, or --tag"
fi

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
cd "$SCRIPT_DIR" || die "cannot change directory to $SCRIPT_DIR"

if [ -f .deploy.env ]; then
  # shellcheck source=/dev/null
  if ! . ./.deploy.env; then
    die "failed to load .deploy.env"
  fi
fi

CF_API_TOKEN="${CF_API_TOKEN:-}"
CF_ZONE_ID="${CF_ZONE_ID:-}"
CF_ZONE="${CF_ZONE:-}"

if [ -z "$CF_API_TOKEN" ]; then
  printf 'Error: CF_API_TOKEN is required.\n' >&2
  printf 'Set it in .deploy.env next to this script, or export it in the environment.\n' >&2
  printf 'Create a token with Zone -> Cache Purge -> Purge permission in the Cloudflare dashboard.\n' >&2
  exit 2
fi

if [ -z "$CF_ZONE_ID" ] && [ -z "$CF_ZONE" ]; then
  printf 'Error: CF_ZONE_ID or CF_ZONE is required.\n' >&2
  printf 'Set CF_ZONE_ID (preferred) or CF_ZONE=example.com in .deploy.env, or export it in the environment.\n' >&2
  exit 2
fi

zone_display="$CF_ZONE_ID"
if [ "$DRY_RUN" -eq 1 ]; then
  if [ -z "$zone_display" ]; then
    zone_display="<zone-id-for-${CF_ZONE}>"
  fi
else
  require_curl
  if [ -z "$zone_display" ]; then
    CF_ZONE_ID=$(resolve_zone_id "$CF_ZONE") || exit 1
    zone_display="$CF_ZONE_ID"
  fi
fi

if [ "$ALL" -eq 1 ] || [ "$SELECTIVE" -eq 0 ]; then
  payload='{"purge_everything":true}'
elif [ "$HAS_URLS" -eq 1 ]; then
  items=""
  for item in "${URLS[@]}"; do
    escaped=$(json_escape "$item")
    if [ -z "$items" ]; then
      items="\"${escaped}\""
    else
      items="${items},\"${escaped}\""
    fi
  done
  payload="{\"files\":[${items}]}"
elif [ "$HAS_PREFIXES" -eq 1 ]; then
  items=""
  for item in "${PREFIXES[@]}"; do
    escaped=$(json_escape "$item")
    if [ -z "$items" ]; then
      items="\"${escaped}\""
    else
      items="${items},\"${escaped}\""
    fi
  done
  payload="{\"prefixes\":[${items}]}"
else
  items=""
  for item in "${TAGS[@]}"; do
    escaped=$(json_escape "$item")
    if [ -z "$items" ]; then
      items="\"${escaped}\""
    else
      items="${items},\"${escaped}\""
    fi
  done
  payload="{\"tags\":[${items}]}"
fi

endpoint="https://api.cloudflare.com/client/v4/zones/${zone_display}/purge_cache"

if [ "$DRY_RUN" -eq 1 ]; then
  printf 'Dry run: no request sent to Cloudflare.\n'
  printf 'POST %s\n' "$endpoint"
  printf 'Content-Type: application/json\n'
  printf '%s\n' "$payload"
  exit 0
fi

if ! raw_response=$(curl -sS -w '\n%{http_code}' -X POST "$endpoint" \
  -H "Authorization: Bearer ${CF_API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d "$payload"); then
  printf 'Error: could not reach the Cloudflare API. Check your network connection and try again.\n' >&2
  exit 1
fi

http_code=${raw_response##*$'\n'}
body=${raw_response%$'\n'*}

case "$http_code" in
  2??) ;;
  *)
    print_api_error "cache purge" "$http_code" "$body"
    exit 1
    ;;
esac

if ! success_true "$body"; then
  print_api_error "cache purge" "$http_code" "$body"
  exit 1
fi

printf '%s\n' "$body"
