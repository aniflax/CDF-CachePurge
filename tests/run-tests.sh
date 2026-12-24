#!/usr/bin/env bash
#
# Mocked test suite for purge-cache.sh — no real Cloudflare credentials or
# network access required. Uses a fake curl placed first on PATH.
#
set -euo pipefail

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SCRIPT_SOURCE="$REPO_ROOT/purge-cache.sh"
BASE_PATH="$PATH"
TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS=0
FAIL=0

pass() {
  PASS=$((PASS + 1))
  printf '  ok: %s\n' "$1"
}

fail() {
  FAIL=$((FAIL + 1))
  printf '  FAIL: %s\n' "$1" >&2
}

assert_contains() {
  haystack=$1
  needle=$2
  label=$3
  case "$haystack" in
    *"$needle"*) pass "$label" ;;
    *) fail "$label (missing: $needle)" ;;
  esac
}

assert_not_contains() {
  haystack=$1
  needle=$2
  label=$3
  case "$haystack" in
    *"$needle"*) fail "$label (found forbidden value: $needle)" ;;
    *) pass "$label" ;;
  esac
}

assert_status() {
  expected=$1
  label=$2
  if [ "$LAST_STATUS" -eq "$expected" ]; then
    pass "$label"
  else
    fail "$label (expected exit $expected, got $LAST_STATUS; output: $LAST_OUTPUT)"
  fi
}

assert_log_contains() {
  needle=$1
  label=$2
  if grep -Fq -- "$needle" "$MOCK_LOG"; then
    pass "$label"
  else
    fail "$label (curl log missing: $needle)"
  fi
}

assert_log_empty() {
  label=$1
  if [ -s "$MOCK_LOG" ]; then
    fail "$label (curl was called: $(cat "$MOCK_LOG"))"
  else
    pass "$label"
  fi
}

MOCK_BIN="$TMP_ROOT/bin"
mkdir -p "$MOCK_BIN"
cat > "$MOCK_BIN/curl" <<'MOCK_CURL'
#!/usr/bin/env bash
set -euo pipefail

log="${MOCK_CURL_LOG:-/dev/null}"
printf '%s\n' "$*" >> "$log"

if [ "${MOCK_CURL_FAIL:-0}" = "1" ]; then
  printf 'curl: (7) Failed to connect to api.cloudflare.com\n' >&2
  exit 7
fi

is_zone_lookup=0
for arg in "$@"; do
  case "$arg" in
    *"/client/v4/zones?name="*) is_zone_lookup=1 ;;
  esac
done

if [ "$is_zone_lookup" -eq 1 ]; then
  body="${MOCK_CURL_ZONE_BODY:-}"
  status="${MOCK_CURL_ZONE_STATUS:-}"
  if [ -z "$status" ]; then
    status="${MOCK_CURL_STATUS:-200}"
  fi
else
  body="${MOCK_CURL_BODY:-}"
  status="${MOCK_CURL_STATUS:-200}"
fi

if [ -z "$body" ]; then
  body='{"success":true,"errors":[],"messages":[],"result":{}}'
fi

wfmt=""
previous=""
for arg in "$@"; do
  if [ "$previous" = "-w" ]; then
    wfmt="$arg"
  fi
  previous="$arg"
done

if [ -n "$wfmt" ]; then
  wfmt="${wfmt//'%{http_code}'/$status}"
  printf '%s' "$body"
  printf '%b' "$wfmt"
else
  printf '%s' "$body"
fi
MOCK_CURL
chmod +x "$MOCK_BIN/curl"

setup_case() {
  CASE_NAME=$1
  printf '\n%s\n' "$CASE_NAME"
  PROJECT_DIR=$(mktemp -d "$TMP_ROOT/case.XXXXXX")
  cp "$SCRIPT_SOURCE" "$PROJECT_DIR/purge-cache.sh"
  chmod +x "$PROJECT_DIR/purge-cache.sh"
  MOCK_LOG="$PROJECT_DIR/curl.log"
  : > "$MOCK_LOG"

  TEST_TOKEN="test-token-123"
  TEST_ZONE_ID="zone123"
  TEST_ZONE=""
  TEST_MOCK_STATUS="200"
  TEST_MOCK_BODY='{"success":true,"errors":[],"messages":[],"result":{"id":"zone123","ttl":0}}'
  TEST_MOCK_ZONE_STATUS=""
  TEST_MOCK_ZONE_BODY=""
  TEST_MOCK_FAIL=""
}

run_script() {
  set +e
  LAST_OUTPUT=$(
    exec 2>&1
    unset CF_API_TOKEN CF_ZONE_ID CF_ZONE
    if [ -n "${TEST_TOKEN:-}" ]; then export CF_API_TOKEN="$TEST_TOKEN"; fi
    if [ -n "${TEST_ZONE_ID:-}" ]; then export CF_ZONE_ID="$TEST_ZONE_ID"; fi
    if [ -n "${TEST_ZONE:-}" ]; then export CF_ZONE="$TEST_ZONE"; fi
    export MOCK_CURL_LOG="$MOCK_LOG"
    export MOCK_CURL_STATUS="${TEST_MOCK_STATUS:-200}"
    export MOCK_CURL_BODY="${TEST_MOCK_BODY:-}"
    export MOCK_CURL_ZONE_STATUS="${TEST_MOCK_ZONE_STATUS:-}"
    export MOCK_CURL_ZONE_BODY="${TEST_MOCK_ZONE_BODY:-}"
    export MOCK_CURL_FAIL="${TEST_MOCK_FAIL:-}"
    export PATH="$MOCK_BIN:$BASE_PATH"
    cd "$PROJECT_DIR" || exit 99
    "$PROJECT_DIR/purge-cache.sh" "$@"
  )
  LAST_STATUS=$?
  set -e
}

# 1. Help and version
setup_case "help and version exit 0 without config or curl"
TEST_TOKEN=""
TEST_ZONE_ID=""
run_script --help
assert_status 0 "help exits 0"
assert_contains "$LAST_OUTPUT" "Usage:" "help prints usage"
assert_contains "$LAST_OUTPUT" "--dry-run" "help lists --dry-run"
assert_log_empty "help makes no network call"

run_script --version
assert_status 0 "version exits 0"
assert_contains "$LAST_OUTPUT" "1.1.0" "version prints version"
assert_log_empty "version makes no network call"

# 2. Argument validation
setup_case "argument validation"
TEST_TOKEN=""
TEST_ZONE_ID=""
run_script --not-a-flag
assert_status 2 "unknown flag exits 2"
assert_contains "$LAST_OUTPUT" "unknown option" "unknown flag is explained"

run_script --url
assert_status 2 "--url without value exits 2"
assert_contains "$LAST_OUTPUT" "requires a value" "--url missing value is explained"

run_script --url https://example.com/a --prefix https://example.com/b --dry-run
assert_status 2 "mixed purge types exit 2"
assert_contains "$LAST_OUTPUT" "only one purge type" "mixed purge types are explained"

run_script --all --tag homepage --dry-run
assert_status 2 "--all combined with selective flag exits 2"
assert_contains "$LAST_OUTPUT" "cannot be combined" "--all conflict is explained"

# 3. Config validation
setup_case "missing configuration fails clearly"
TEST_TOKEN=""
run_script --dry-run
assert_status 2 "missing CF_API_TOKEN exits 2"
assert_contains "$LAST_OUTPUT" "CF_API_TOKEN" "missing token is named"
assert_log_empty "missing token makes no network call"

TEST_TOKEN="test-token-123"
TEST_ZONE_ID=""
TEST_ZONE=""
run_script --dry-run
assert_status 2 "missing zone config exits 2"
assert_contains "$LAST_OUTPUT" "CF_ZONE_ID" "missing zone config is named"
assert_log_empty "missing zone config makes no network call"

# 4. Dry-run payloads and token redaction
setup_case "dry-run output"
run_script --dry-run
assert_status 0 "default dry-run exits 0"
assert_contains "$LAST_OUTPUT" "https://api.cloudflare.com/client/v4/zones/zone123/purge_cache" "dry-run prints endpoint"
assert_contains "$LAST_OUTPUT" '{"purge_everything":true}' "default dry-run prints purge_everything payload"
assert_not_contains "$LAST_OUTPUT" "test-token-123" "dry-run does not leak token"
assert_log_empty "dry-run makes no network call"

run_script --all --dry-run
assert_status 0 "--all dry-run exits 0"
assert_contains "$LAST_OUTPUT" '{"purge_everything":true}' "--all dry-run prints purge_everything payload"

run_script --url https://example.com/a --url https://example.com/b --dry-run
assert_status 0 "--url dry-run exits 0"
assert_contains "$LAST_OUTPUT" '{"files":["https://example.com/a","https://example.com/b"]}' "repeatable --url builds files array"

run_script --prefix https://example.com/assets/ --dry-run
assert_status 0 "--prefix dry-run exits 0"
assert_contains "$LAST_OUTPUT" '{"prefixes":["https://example.com/assets/"]}' "--prefix builds prefixes array"

run_script --tag homepage --dry-run
assert_status 0 "--tag dry-run exits 0"
assert_contains "$LAST_OUTPUT" '{"tags":["homepage"]}' "--tag builds tags array"

run_script --url 'https://example.com/a"b' --dry-run
assert_status 0 "quoted --url dry-run exits 0"
assert_contains "$LAST_OUTPUT" '{"files":["https://example.com/a\"b"]}' "JSON strings are escaped safely"
assert_log_empty "selective dry-runs make no network call"

TEST_ZONE_ID=""
TEST_ZONE="example.com"
run_script --tag homepage --dry-run
assert_status 0 "dry-run with CF_ZONE only exits 0"
assert_contains "$LAST_OUTPUT" "<zone-id-for-example.com>" "dry-run shows zone lookup placeholder"
assert_log_empty "dry-run with CF_ZONE does not call lookup API"

# 5. .deploy.env loading
setup_case ".deploy.env configuration"
TEST_TOKEN=""
TEST_ZONE_ID=""
TEST_ZONE=""
cat > "$PROJECT_DIR/.deploy.env" <<'EOF'
CF_API_TOKEN=file-token-secret
CF_ZONE_ID=filezone456
EOF
run_script --dry-run
assert_status 0 "dry-run loads .deploy.env"
assert_contains "$LAST_OUTPUT" "zones/filezone456/purge_cache" ".deploy.env zone ID is used"
assert_not_contains "$LAST_OUTPUT" "file-token-secret" ".deploy.env token is not printed"
assert_log_empty ".deploy.env dry-run makes no network call"

# 6. Successful API calls
setup_case "successful purge requests"
run_script
assert_status 0 "default purge exits 0"
assert_contains "$LAST_OUTPUT" '"success":true' "success response is printed"
assert_not_contains "$LAST_OUTPUT" "test-token-123" "success output does not leak token"
assert_log_contains "https://api.cloudflare.com/client/v4/zones/zone123/purge_cache" "default purge calls purge endpoint"
assert_log_contains '{"purge_everything":true}' "default purge sends purge_everything payload"
assert_log_contains "Authorization: Bearer test-token-123" "purge sends bearer auth header"

run_script --tag cachetag
assert_status 0 "--tag purge exits 0"
assert_log_contains '{"tags":["cachetag"]}' "--tag sends tags payload"

# 7. Zone auto-lookup
setup_case "zone lookup via CF_ZONE"
TEST_ZONE_ID=""
TEST_ZONE="example.com"
TEST_MOCK_ZONE_BODY='{"success":true,"errors":[],"messages":[],"result":[{"id":"abcdef1234567890","name":"example.com"}]}'
run_script
assert_status 0 "zone lookup purge exits 0"
assert_log_contains "https://api.cloudflare.com/client/v4/zones?name=example.com" "zone lookup calls zones endpoint"
assert_log_contains "https://api.cloudflare.com/client/v4/zones/abcdef1234567890/purge_cache" "resolved zone ID is used for purge"

setup_case "zone lookup failure"
TEST_ZONE_ID=""
TEST_ZONE="example.com"
TEST_MOCK_ZONE_BODY='{"success":true,"errors":[],"messages":[],"result":[]}'
run_script
assert_status 1 "unresolved zone exits 1"
assert_contains "$LAST_OUTPUT" "could not find a Cloudflare zone ID" "unresolved zone error is clear"

# 8. API and network error handling
setup_case "API error handling"
TEST_MOCK_STATUS="403"
TEST_MOCK_BODY='{"success":false,"errors":[{"code":10000,"message":"Authentication error"}],"messages":[],"result":null}'
run_script
assert_status 1 "HTTP 403 exits 1"
assert_contains "$LAST_OUTPUT" "HTTP 403" "HTTP status is reported"
assert_contains "$LAST_OUTPUT" "Authentication error" "API error message is reported"
assert_not_contains "$LAST_OUTPUT" "test-token-123" "error output does not leak token"

TEST_MOCK_STATUS="200"
TEST_MOCK_BODY='{"success":false,"errors":[{"code":1001,"message":"Invalid URL"}],"messages":[],"result":null}'
run_script --url https://example.com/bad
assert_status 1 "success:false with HTTP 200 exits 1"
assert_contains "$LAST_OUTPUT" "Invalid URL" "success:false error is reported"

TEST_MOCK_BODY='{"success":true,"errors":[],"messages":[],"result":{}}'
TEST_MOCK_FAIL="1"
run_script
assert_status 1 "curl connection failure exits 1"
assert_contains "$LAST_OUTPUT" "could not reach the Cloudflare API" "network failure is explained"
assert_not_contains "$LAST_OUTPUT" "test-token-123" "network error does not leak token"

printf '\nResults: %d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
