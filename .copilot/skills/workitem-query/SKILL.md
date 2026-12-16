---
name: workitem-query
description: Use when the user asks to find, search, list or inspect SiDaNet defects, bugs, tasks or backlog items in Azure DevOps (shs-me-dev/ct.sidanet), CV (apollo TFS) or CTS (demeter TFS), e.g. "is there a defect about boot time", "show CV62860", "open CTS defects for NRU".
---

# Work Item Query (ADO / CV / CTS)

Helper: `~/.copilot/skills/workitem-query/wi.py` (python3 + curl, no extra packages).

## Trackers

| Key | Server | Project | Auth | Default types |
|---|---|---|---|---|
| `ado` | https://dev.azure.com/shs-me-dev | `ct.sidanet` | `az` access token | Bug, Task, Issue, User Story |
| `cv` | https://apollo.siemens-healthineers.com/tfs/CV.TPC | `CV` | Kerberos | Defect |
| `cts` | https://demeter.siemens-healthineers.com/tfs/CT | `CTS` | Kerberos | Defect |

Web links: `<server>/<project>/_workitems/edit/<id>`.

Old host names `tfs.healthcare.siemens.com:8090` and `demeter.healthcare.siemens.com`
(still in old ADO descriptions) no longer resolve - rewrite them to the hosts above.

## Conventions

- CV/CTS defects are mirrored into `ado` as **Tasks** whose title starts with the
  origin id: `CV62860: ...`, `CTS2175346: ...`, sometimes `CT2205035:` (= CTS) or
  `ME61811:` (= CV). The ado description links the origin. Mirror state can
  diverge from the origin (e.g. ado 7088 Closed, CV62860 still In Decision) -
  always check the origin when state matters.
- In CV/CTS, SiDaNet defects have `[Siemens.Defect.Product] = 'SiDaNet'`
  (`ProductNr` 10856790 in CV, `SDN` in CTS). `search` applies this filter for
  cv/cts unless `--all-products`.
- Useful CV/CTS fields: `Siemens.IKM.Common.ProductRelease`,
  `Siemens.Defect.FoundInVersion`, `Siemens.Defect.FoundInPhase`.
- Finished states: ado `Closed`/`Removed`; CV/CTS `Done`/`Terminated`.
  Open CV/CTS states seen: `Created`, `In Decision`, `In Work`, `Implemented`,
  `Ready`, `In Observation`.
- WIQL: `[System.AreaPath]` does not support `CONTAINS` - use `UNDER`.
  `CONTAINS` is substring, `CONTAINS WORDS` is word match. Quote `'` as `''`.

## Usage

```bash
W=~/.copilot/skills/workitem-query/wi.py
$W check                                         # kinit ticket + reachability of all three
$W search boot reboot "startup time" --open      # OR over titles, all trackers
$W search -t cv,cts "boot time" "60 sec" -v      # -v prints the generated WIQL
$W search -t ado --desc "appTimes"               # search descriptions instead
$W search -t cts NRU --all-products --state "In Work"
$W show cv 62860 65330                           # details, custom fields, relations
$W show ado 7088 --fields                        # dump every field
$W wiql cts "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject]='CTS' AND [System.Id] = 805100"
```

Search broadly first (several synonyms: boot, reboot, startup, start-up, bootup,
"too long", seconds, minute), then `show` the candidates. Report: id, tracker,
state, release, and whether an ado mirror exists and agrees.

## Authentication / setup (system-level, not in dotfiles)

On failure, run `wi.py check` and fix what it reports:

- **Kerberos (cv, cts):** needs `/etc/krb5.conf` with
  `default_realm = AD005.ONEHC.NET` (package `krb5-user`; KDCs come from DNS SRV).
  New WSL distro:
  `echo "krb5-config krb5-config/default_realm string AD005.ONEHC.NET" | sudo debconf-set-selections && sudo apt install krb5-user`.
  Ask the **user** to run `kinit z003tnse@AD005.ONEHC.NET` in their own terminal
  (password prompt; ticket in `/tmp/krb5cc_1000`, valid ~4h). The cache file can
  take a few seconds to appear - retry before concluding it failed.
- **ado:** needs `az` (Debian package `azure-cli`, ships the `azure-devops`
  extension). Login once with
  `az login --use-device-code --allow-no-subscriptions` (user completes the
  device code in a browser; the Siemens AG / teamplay tenant warnings are
  harmless, Siemens Healthineers tenant suffices). Token cache: `~/.azure/`
  (do not commit).
- Host unreachable (`000`) means VPN/DNS, not credentials.
