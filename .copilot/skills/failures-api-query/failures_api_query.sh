#!/usr/bin/env bash
set -euo pipefail

DEFAULT_BASE_URL="https://erlh1rda.med.siemens.de/tests"
DEFAULT_QUERY="pc=109&result=KO,SE,TE"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/overview-agent"
CREDS_FILE="$CONFIG_DIR/failures-api.env"

usage() {
  cat <<'EOF'
Usage: failures_api_query.sh [options]

Options:
  --base-url URL           Base tests URL (default: https://erlh1rda.med.siemens.de/tests)
  --endpoint PATH          API path (default: /api/failures/; use /api/grep/ for content search)
  --query QUERY            Query string, without leading '?'
  --count-only             Print only the count field ("count" or "matched" for /api/grep/)
  --show-window            Print count plus resolved window
  --compact                Print compact JSON without large text fields
  --lean                   Print minimal JSON for quick triage
  --reset-credentials      Delete stored credentials and prompt again
  -h, --help               Show this help

Examples:
  failures_api_query.sh --query 'pc=109&result=KO,SE,TE'
  failures_api_query.sh --query 'window=tonight&pc=109&result=KO,SE,TE&focus=protection' --count-only
  failures_api_query.sh --query 'pc=109&result=KO,SE,TE&focus=protection' --compact
  failures_api_query.sh --query 'pc=109&result=KO,SE,TE&focus=protection' --lean
  failures_api_query.sh --endpoint /api/grep/ --query 'runtime=5-0-1-5223&grep=diagPortsTable+is+not+valid&result=KO,SE,TE' --count-only
EOF
}

log() {
  printf '%s\n' "$*" >&2
}

assert_tty() {
  if [[ ! -t 0 ]]; then
    log "No interactive TTY available for credential prompt."
    log "Run this command in an interactive terminal once to save credentials."
    exit 2
  fi
}

write_credentials() {
  local base_url="$1"
  local auth_mode="$2"
  local username="$3"
  local password="$4"
  local cookie_header="$5"

  mkdir -p "$CONFIG_DIR"
  chmod 700 "$CONFIG_DIR"
  umask 077
  cat > "$CREDS_FILE" <<EOF
BASE_URL='$base_url'
AUTH_MODE='$auth_mode'
USERNAME='$username'
PASSWORD='$password'
COOKIE_HEADER='$cookie_header'
EOF
  chmod 600 "$CREDS_FILE"
}

prompt_credentials() {
  assert_tty
  log "No stored API credentials found at $CREDS_FILE"
  log "Enter credentials once; they will be stored with mode 600."

  local base_url
  local auth_mode
  local username=""
  local password=""
  local cookie_header=""

  read -r -p "Base URL [$DEFAULT_BASE_URL]: " base_url
  base_url="${base_url:-$DEFAULT_BASE_URL}"

  read -r -p "Auth mode [cookie/form/basic] (default: form): " auth_mode
  auth_mode="${auth_mode:-form}"

  case "$auth_mode" in
    cookie)
      log "Paste cookie header value, e.g. sessionid=...; csrftoken=..."
      read -r -s -p "Cookie header: " cookie_header
      printf '\n' >&2
      if [[ -z "$cookie_header" ]]; then
        log "Cookie header cannot be empty."
        exit 2
      fi
      ;;
    form|basic)
      read -r -p "Username: " username
      read -r -s -p "Password: " password
      printf '\n' >&2
      if [[ -z "$username" || -z "$password" ]]; then
        log "Username and password are required for user/password auth."
        exit 2
      fi
      ;;
    *)
      log "Unsupported auth mode: $auth_mode"
      exit 2
      ;;
  esac

  write_credentials "$base_url" "$auth_mode" "$username" "$password" "$cookie_header"
}

base_url=""
api_path="/api/failures/"
query="$DEFAULT_QUERY"
count_only=0
show_window=0
compact=0
lean=0
reset_credentials=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-url)
      shift
      base_url="${1:-}"
      ;;
    --endpoint)
      shift
      api_path="${1:-/api/failures/}"
      ;;
    --query)
      shift
      query="${1:-}"
      ;;
    --count-only)
      count_only=1
      ;;
    --show-window)
      show_window=1
      ;;
    --compact)
      compact=1
      ;;
    --lean)
      lean=1
      ;;
    --reset-credentials)
      reset_credentials=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      log "Unknown option: $1"
      usage
      exit 2
      ;;
  esac
  shift || true
done

if [[ "$reset_credentials" -eq 1 ]]; then
  rm -f "$CREDS_FILE"
fi

if [[ ! -f "$CREDS_FILE" ]]; then
  prompt_credentials
fi

# shellcheck source=/dev/null
source "$CREDS_FILE"

if [[ -n "$base_url" ]]; then
  BASE_URL="$base_url"
fi

endpoint="${BASE_URL%/}${api_path}?${query}"
login_url="${BASE_URL%/}/auth/login/?next=/tests/"

http_get_with_auth() {
  local mode="$1"
  local body_file="$2"
  local code

  case "$mode" in
    cookie)
      code="$(curl --silent --show-error --location --output "$body_file" --write-out '%{http_code}' --header "Cookie: $COOKIE_HEADER" "$endpoint")"
      ;;
    basic)
      code="$(curl --silent --show-error --location --output "$body_file" --write-out '%{http_code}' --user "$USERNAME:$PASSWORD" "$endpoint")"
      ;;
    form)
      local jar_file
      local login_body_file
      local csrf
      local rc

      jar_file="$(mktemp)"
      login_body_file="$(mktemp)"

      if ! curl --silent --show-error --location --cookie-jar "$jar_file" --cookie "$jar_file" --output "$login_body_file" "$login_url" >/dev/null; then
        rm -f "$jar_file" "$login_body_file"
        return 2
      fi

      csrf="$(sed -n "s/.*name=\"csrfmiddlewaretoken\" value=\"\([^\"]*\)\".*/\1/p" "$login_body_file" | head -n1)"
      if [[ -z "$csrf" ]]; then
        log "Could not extract CSRF token from login page at $login_url"
        rm -f "$jar_file" "$login_body_file"
        return 2
      fi

      if ! curl --silent --show-error --location \
        --cookie-jar "$jar_file" \
        --cookie "$jar_file" \
        --header "Referer: $login_url" \
        --data-urlencode "csrfmiddlewaretoken=$csrf" \
        --data-urlencode "username=$USERNAME" \
        --data-urlencode "password=$PASSWORD" \
        --data-urlencode "next=/tests/" \
        --data-urlencode "-submit=" \
        --output /dev/null \
        "$login_url"; then
        rm -f "$jar_file" "$login_body_file"
        return 2
      fi

      code="$(curl --silent --show-error --location --output "$body_file" --write-out '%{http_code}' --cookie "$jar_file" "$endpoint")"
      rc=$?
      rm -f "$jar_file" "$login_body_file"
      if [[ "$rc" -ne 0 ]]; then
        return "$rc"
      fi
      ;;
    *)
      log "Invalid auth mode: $mode"
      return 2
      ;;
  esac

  printf '%s' "$code"
}

response_body_file="$(mktemp)"
trap 'rm -f "$response_body_file"' EXIT

http_code="$(http_get_with_auth "$AUTH_MODE" "$response_body_file")"

if [[ "$AUTH_MODE" == "basic" && "$http_code" == "403" ]]; then
  # Many deployments use session-based auth only; retry via login form.
  http_code="$(http_get_with_auth form "$response_body_file")"
fi

if [[ "$http_code" != "200" ]]; then
  log "API request failed with HTTP $http_code"
  head -c 400 "$response_body_file" >&2 || true
  printf '\n' >&2
  exit 22
fi

print_count() {
  if command -v python3 >/dev/null 2>&1; then
    # /api/grep/ uses 'matched'; all other endpoints use 'count'
    python3 -c "import json,sys; d=json.load(sys.stdin); print(d['matched'] if 'matched' in d else d.get('count', ''))" < "$response_body_file"
    return
  fi

  if command -v jq >/dev/null 2>&1; then
    jq -r 'if .matched != null then .matched else (.count // "") end' < "$response_body_file"
    return
  fi

  log "Need python3 or jq to parse JSON output."
  exit 2
}

print_window() {
  if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY' < "$response_body_file"
import json, sys
d = json.load(sys.stdin)
w = d.get('window', {})
cnt = d['matched'] if 'matched' in d else d.get('count')
print(f"count={cnt}")
if 'results_checked' in d:
    print(f"results_checked={d['results_checked']}")
if d.get('truncated'):
    print("truncated=true")
print(f"from={w.get('from')}")
print(f"to={w.get('to')}")
PY
    return
  fi

  if command -v jq >/dev/null 2>&1; then
    jq -r '[(if .matched != null then "count=" + (.matched|tostring) else "count=" + ((.count // "")|tostring) end), (if .results_checked then "results_checked=" + (.results_checked|tostring) else empty end), "from=" + ((.window.from // "")|tostring), "to=" + ((.window.to // "")|tostring)] | .[]' < "$response_body_file"
    return
  fi

  log "Need python3 or jq to parse JSON output."
  exit 2
}

print_compact() {
  if command -v python3 >/dev/null 2>&1; then
    RESPONSE_BODY_FILE="$response_body_file" python3 - <<'PY'
import json
import os
import re

def first_signal_line(text: str) -> str:
    if not text:
        return ""
    for raw in text.splitlines():
        s = raw.strip()
        if not s:
            continue
        low = s.lower()
        if "list of errors" in low or "err no." in low or "--------" in low:
            continue
        m = re.search(r"\|\s*(.+)$", s)
        if m:
            cand = m.group(1).strip()
            if cand and "type of " not in cand.lower():
                return cand
        return s
    return ""

with open(os.environ["RESPONSE_BODY_FILE"], "r", encoding="utf-8") as f:
    d = json.load(f)

out = {
    "count": d.get("count"),
    "window": d.get("window"),
    "filters": d.get("filters"),
    "results": [],
}

for r in d.get("results", []):
    errs = r.get("errors") or ""
    out["results"].append({
        "id": r.get("id"),
        "result": r.get("result"),
        "result_label": r.get("result_label"),
        "started_at": r.get("started_at"),
        "pc": r.get("pc"),
        "test_case": r.get("test_case"),
        "runtime": r.get("runtime"),
        "known_defects": r.get("known_defects"),
        "needs_ticket": r.get("needs_ticket"),
        "investigate": r.get("investigate"),
        "log_url": r.get("log_url"),
        "result_page_url": r.get("result_page_url"),
        "error_size": len(errs),
        "error_signature": first_signal_line(errs),
    })

print(json.dumps(out, indent=2))
PY
    return
  fi

  if command -v jq >/dev/null 2>&1; then
    jq '{count, window, filters, results: [.results[] | {id, result, result_label, started_at, pc, test_case, runtime, known_defects, needs_ticket, investigate, log_url, result_page_url, error_size: ((.errors // "") | length)}]}' < "$response_body_file"
    return
  fi

  log "Need python3 or jq to parse compact JSON output."
  exit 2
}

print_lean() {
  if command -v python3 >/dev/null 2>&1; then
    RESPONSE_BODY_FILE="$response_body_file" python3 - <<'PY'
import json
import os

with open(os.environ["RESPONSE_BODY_FILE"], "r", encoding="utf-8") as f:
    d = json.load(f)

out = {
    "count": d.get("count"),
    "window": d.get("window"),
    "results": [],
}

for r in d.get("results", []):
    runtime = r.get("runtime") or {}
    out["results"].append({
        "id": r.get("id"),
        "result": r.get("result"),
        "started_at": r.get("started_at"),
        "test_case": r.get("test_case"),
        "runtime": runtime.get("slug") or runtime.get("name") or runtime.get("id"),
    })

print(json.dumps(out, indent=2))
PY
    return
  fi

  if command -v jq >/dev/null 2>&1; then
    jq '{count, window, results: [.results[] | {id, result, started_at, test_case, runtime: (.runtime.slug // .runtime.name // .runtime.id)}]}' < "$response_body_file"
    return
  fi

  log "Need python3 or jq to parse lean JSON output."
  exit 2
}

if [[ "$count_only" -eq 1 ]]; then
  print_count
  exit 0
fi

if [[ "$show_window" -eq 1 ]]; then
  print_window
  exit 0
fi

if [[ "$compact" -eq 1 ]]; then
  print_compact
  exit 0
fi

if [[ "$lean" -eq 1 ]]; then
  print_lean
  exit 0
fi

if command -v jq >/dev/null 2>&1; then
  jq . < "$response_body_file"
else
  cat "$response_body_file"
fi
