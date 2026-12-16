---
name: analyse-coredump
description: Use when the user asks to find nightly core dumps and pinpoint crash locations from downloaded core artifacts, especially by combining failures API triage with gdb-multiarch analysis on ARM/musl targets.
---

# Analyse Core Dump

Use this skill to triage and analyze SiDaNet core dumps end-to-end:
1. Find relevant failing runs (typically via failures API).
2. Locate and download core/report/syslog artifacts.
3. Extract crash location with gdb-multiarch.
4. Decide whether it looks like regression vs known issue.

## When To Use

Use for requests like:
- Which core dumps happened last night?
- Is this a new regression?
- Where exactly did the process crash?
- Can you extract request/table context from the core?

## Preconditions

- Core artifact (.core.gz) is available in Jenkins artifacts.
- Matching target executable and debug symbols exist in workspace build output.
- gdb-multiarch is installed.

Expected legacy layout in a sidanet checkout (run commands from its root; build the matching runtime first):
- Executable + symbols:
  - build/application/bin/<exe>
  - build/application/bin/<exe>.dbg
- App shared libs (+ .dbg pairs):
  - build/application/lib/
- Sysroot:
  - build/system/rootfs/_install/
- GDB helper script:
  - application/_tools/scripts/coredump.gdb

## Data Discovery Workflow

Start from failures API skill outputs:
1. Query failures with a window and filters.
2. Prefer has=.core.gz on /tests/api/failures/ when available.
3. Use result id and log_url to open artifact index.
4. Confirm presence of:
   - fatal_*.report
   - fatal_*.syslog
   - *.core.gz

Useful heuristics:
- Nightly windows are 18:00-based and can roll over quickly.
- If unscoped API queries are unstable, scope by pc/runtime and aggregate.
- fatal report names and core filenames usually embed process + pid.

## Core Analysis Workflow

### 1) Download and unpack

```bash
mkdir -p build/tmp/core_work
cd build/tmp/core_work
curl -fsSLO '<core-url>.core.gz'
gzip -cd '<file>.core.gz' > '<file>.core'
```

### 2) Primary stack extraction (recommended)

Use the helper script from the sidanet checkout:

```bash
gdb-multiarch -q -batch \
  -x application/_tools/scripts/coredump.gdb \
  build/application/bin/<exe>.dbg \
  build/tmp/core_work/<file>.core
```

This script already handles:
- solib-search-path to build/application/lib/
- sysroot to build/system/rootfs/_install/
- manual musl symbol load (for broken absolute ld-musl symlink case)
- capped backtrace depth to avoid infinite __clone unwind loops

### 3) If needed, extract locals in crashing frame

```bash
gdb-multiarch -q -batch \
  -x application/_tools/scripts/coredump.gdb \
  build/application/bin/<exe>.dbg \
  build/tmp/core_work/<file>.core \
  -ex 'frame 0' \
  -ex 'info locals' \
  -ex 'bt full'
```

### 4) Thread triage rule

Session-proven heuristic:
- Start with the crashing/main thread first (usually thread 1 / frame at SIGSEGV).
- Trace thread (`TraceThreadEntry`, often parked in __clone/open64) is usually idle/noise.
- Only investigate trace thread deeply if main-thread crash location is missing/corrupt.

## Interpreting Common Output

Expected/benign warnings in this setup:
- "core file may not match specified executable file"
- missing libthread_db
- missing symbols in stripped system libs

These warnings do not invalidate a clear frame-0 source location when:
- BuildID aligns for exe/dbg pair.
- Frame-0 resolves to concrete source file + line.
- Locals show coherent state (for example null pointer at dereference site).

## Regression Triage Checklist

After locating crash site:
1. Compare runtime in failing result vs previous runtime.
2. Check known_defects tags in failure record.
3. Check if same function/line appears in multiple recent cores.
4. Check if same test case and same request path reproduce.
5. If same signature appears across runtimes with known defect tag, likely known issue.
6. If new location/signature without known defect mapping, treat as likely regression.

## Practical Commands

Find failures that include core dumps (night window):

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh \
  --query 'window=yesterday&result=KO,SE,TE&has=.core.gz&limit=500' --compact
```

Inspect one result deeply:

```bash
~/.copilot/skills/failures-api-query/failures_api_query.sh --query 'result_id=267292'
```

## Agent Rules

- Do not ask for passwords in chat.
- Use existing failures-api skill/script to discover candidates.
- Prefer evidence from frame 0 and main thread before side threads.
- Include exact crash location (file, function, line) in result summary.
- Include artifact URLs and result ids used for traceability.
- State uncertainty when symbol mismatch warnings prevent confident attribution.
