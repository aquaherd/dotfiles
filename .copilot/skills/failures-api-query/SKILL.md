---
name: failures-api-query
description: Use when the user asks to retrieve or count nightly test failures from the overview dashboard API, especially by pc, runtime, test case, result, protection focus, or when searching for text patterns inside test artifact files (.dbg/.log/.report/.syslog).
---

# Failures API Query

Use this skill to query the dashboard at /tests/api/ for agent-friendly JSON results.

## Goal

Return reliable counts and result lists for failure-focused questions such as:
- Retrieve all failures from tonight on pc109
- Focus only on protection module failures
- Filter by runtime, test case, and result type
- Count how many test runs saw a specific message in their .dbg files (use /api/grep/)

## Query Endpoint

- Base path: /tests/api/failures/
- Main filters:
  - window=<tonight|today|custom server value>
  - result=KO,SE,TE
  - result_id=123,124
  - runtime=<id|slug|name>
  - pc=<id|name>
  - test_case=<id|name>
  - focus=protection
  - limit=1000

## Credential Handling (Linux)

Use the helper script next to this skill:
- ~/.copilot/skills/failures-api-query/failures_api_query.sh

Credential storage location:
- ${XDG_CONFIG_HOME:-$HOME/.config}/overview-agent/failures-api.env

The script behavior:
1. If credentials are missing, it prompts once in terminal.
2. It stores credentials with restrictive permissions (directory 700, file 600).
3. It reuses stored credentials on later runs.

Supported auth modes:
- cookie: supply Cookie header value from an authenticated browser session
- form: supply username and password; script logs in at `/tests/auth/login/` and reuses session cookies
- basic: direct HTTP basic auth (some deployments reject this with 403)

Recommended mode:
- Use `form` when authenticating with username/password.

## Workflow

1. Build a query string from the user request.
2. Add narrowing filters early (`focus=protection`, `runtime`, `test_case`) to keep payload small.
3. If only a count is needed, use `--count-only` directly (single call).
4. If time boundaries are needed, use `--show-window` (single call).
5. For list analysis, use `--compact` first; fetch full payload only for deep dives.
6. For fastest triage summaries, use `--lean`.
7. Add `window=...` only when the user explicitly asks for a time window (for example "tonight").
8. Return count and window when relevant.

## Commands

Count all failure results for pc109 tonight:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'window=tonight&pc=109&result=KO,SE,TE' --count-only
```

Count protection-focused failures for pc109 tonight:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'window=tonight&pc=109&result=KO,SE,TE&focus=protection' --count-only
```

Show count with server-resolved window:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'window=tonight&pc=109&result=KO,SE,TE' --show-window
```

Get compact list output without the large `errors` field:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'pc=109&result=KO,SE,TE&focus=protection' --compact
```

Get ultra-lean list output for quick triage:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'pc=109&result=KO,SE,TE&focus=protection' --lean
```

Filter by runtime and test case:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'pc=109&runtime=5-0-1-5205&test_case=TC_PM_reintegration&result=KO,SE,TE' --compact
```

## Grep Endpoint

Use /api/grep/ to answer "how many runs saw message X in their .dbg files?" without
iterating through individual results. It scans the specified file type server-side and
returns only results where the pattern matched.

- Base path: /tests/api/grep/
- Additional required parameter: `grep=<pattern>` (case-insensitive substring)
- Optional: `ext=.dbg|.log|.report|.syslog` (default .dbg), `case_sensitive=1`
- All common filters apply (runtime, pc, test_case, result, window, from/to, limit)
- Response key for count: `matched` (not `count`); also includes `results_checked` and `truncated`

Count how many test runs for runtime 5.0.1.5223 saw "diagPortsTable is not valid" in .dbg files:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh \
  --endpoint /api/grep/ \
  --query 'runtime=5-0-1-5223&grep=diagPortsTable+is+not+valid&result=KO,SE,TE&limit=1000' \
  --count-only
```

Narrow to a specific test case and show the full matched list:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh \
  --endpoint /api/grep/ \
  --query 'runtime=5-0-1-5223&test_case=TC_PushUpdate&grep=diagPortsTable+is+not+valid' \
  --compact
```

## Agent Rules

- Do not ask for passwords in chat.
- Let the script prompt in the user terminal when credentials are not present.
- If credentials need to be changed, run with --reset-credentials.
- Do not run duplicate calls for count and window unless both are explicitly requested.
- For "how many times did X appear in logs" questions, prefer /api/grep/ over iterating /api/failures/ + /api/results/{id}/file.
