#!/usr/bin/env python3
"""Query SiDaNet work items in Azure DevOps (ado), CV (apollo TFS) and CTS (demeter TFS).

Auth: ado uses an `az` access token, cv/cts use Kerberos (curl --negotiate).
"""
import argparse
import html
import json
import os
import re
import subprocess
import sys

TRACKERS = {
    "ado": {"base": "https://dev.azure.com/shs-me-dev", "project": "ct.sidanet", "auth": "az",
            "types": ["Bug", "Task", "Issue", "User Story"]},
    "cv": {"base": "https://apollo.siemens-healthineers.com/tfs/CV.TPC", "project": "CV", "auth": "krb",
           "types": ["Defect"]},
    "cts": {"base": "https://demeter.siemens-healthineers.com/tfs/CT", "project": "CTS", "auth": "krb",
            "types": ["Defect"]},
}
ADO_RESOURCE = "499b84ac-1321-427f-aa17-267ca6975798"
LIST_FIELDS = "System.Id,System.WorkItemType,System.State,System.ChangedDate,System.AreaPath,System.Title"
_token = None


def fail(msg):
    sys.exit(f"wi: {msg}")


def ado_token():
    global _token
    if _token is None:
        r = subprocess.run(["az", "account", "get-access-token", "--resource", ADO_RESOURCE,
                            "--query", "accessToken", "-o", "tsv"], capture_output=True, text=True,
                           env={**os.environ, "PYTHONWARNINGS": "ignore"})
        if r.returncode or not r.stdout.strip():
            fail("ado: no az token - run: az login --use-device-code --allow-no-subscriptions")
        _token = r.stdout.strip()
    return _token


def call(tracker, path, body=None):
    t = TRACKERS[tracker]
    cmd = ["curl", "-s", "-m", "120", "-w", "\n%{http_code}", "-H", "Content-Type: application/json"]
    if t["auth"] == "krb":
        cmd += ["--negotiate", "-u", ":"]
    else:
        cmd += ["-H", f"Authorization: Bearer {ado_token()}"]
    if body is not None:
        cmd += ["-X", "POST", "-d", json.dumps(body)]
    out = subprocess.run(cmd + [t["base"] + path], capture_output=True, text=True).stdout
    payload, _, code = out.rpartition("\n")
    if code == "401":
        fail(f"{tracker}: 401 - " + ("run kinit (ticket missing/expired)" if t["auth"] == "krb" else "run az login"))
    if code == "000":
        fail(f"{tracker}: host unreachable (VPN/DNS?)")
    try:
        data = json.loads(payload)
    except json.JSONDecodeError:
        fail(f"{tracker}: HTTP {code}: {payload[:300]}")
    if code != "200":
        fail(f"{tracker}: HTTP {code}: {data.get('message', payload[:300])}")
    return data


def wiql(tracker, query, top):
    proj = TRACKERS[tracker]["project"]
    data = call(tracker, f"/{proj}/_apis/wit/wiql?$top={top}&api-version=5.0", {"query": query})
    return [w["id"] for w in data.get("workItems", [])]


def fetch(tracker, ids, expand=False):
    items = []
    for i in range(0, len(ids), 200):
        q = f"ids={','.join(map(str, ids[i:i + 200]))}&api-version=5.0"
        q += "&$expand=relations" if expand else f"&fields={LIST_FIELDS}"
        items += call(tracker, f"/_apis/wit/workitems?{q}")["value"]
    order = {v: n for n, v in enumerate(ids)}
    return sorted(items, key=lambda w: order.get(w["id"], 0))


def strip(s):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", str(s or "")))).strip()


def person(v):
    return v.get("displayName", "") if isinstance(v, dict) else (v or "")


def esc(s):
    return s.replace("'", "''")


def print_list(tracker, ids):
    print(f"# {tracker}: {len(ids)} hit(s)")
    for w in fetch(tracker, ids) if ids else []:
        f = w["fields"]
        print(" | ".join([str(w["id"]), f.get("System.WorkItemType", ""), f.get("System.State", ""),
                          f.get("System.ChangedDate", "")[:10], f.get("System.AreaPath", ""),
                          f.get("System.Title", "")]))


def build_search(tracker, args):
    t = TRACKERS[tracker]
    field = "[System.Description]" if args.desc else "[System.Title]"
    cond = [f"[System.TeamProject] = '{t['project']}'"]
    types = args.type.split(",") if args.type else t["types"]
    cond.append("[System.WorkItemType] IN (" + ",".join(f"'{esc(x)}'" for x in types) + ")")
    if args.terms:
        cond.append("(" + " OR ".join(f"{field} CONTAINS '{esc(x)}'" for x in args.terms) + ")")
    if tracker in ("cv", "cts") and not args.all_products:
        cond.append("[Siemens.Defect.Product] = 'SiDaNet'")
    if args.open:
        cond.append("[System.State] NOT IN ('Closed','Done','Terminated','Removed','Resolved')")
    if args.state:
        cond.append("[System.State] IN (" + ",".join(f"'{esc(x)}'" for x in args.state.split(",")) + ")")
    return f"SELECT [System.Id] FROM WorkItems WHERE {' AND '.join(cond)} ORDER BY [System.ChangedDate] DESC"


def cmd_search(args):
    for tr in args.trackers.split(","):
        q = build_search(tr, args)
        if args.verbose:
            print(f"-- {tr} WIQL: {q}", file=sys.stderr)
        print_list(tr, wiql(tr, q, args.top))
        print()


def cmd_wiql(args):
    print_list(args.tracker, wiql(args.tracker, args.query, args.top))


def cmd_show(args):
    ids = [int(x) for x in re.split(r"[,\s]+", " ".join(args.ids)) if x]
    for w in fetch(args.tracker, ids, expand=True):
        f = w["fields"]
        print(f"#{w['id']} [{f.get('System.WorkItemType')} / {f.get('System.State')}] {f.get('System.Title')}")
        print(f"   created {f.get('System.CreatedDate', '')[:10]} by {person(f.get('System.CreatedBy'))}"
              f" | assigned {person(f.get('System.AssignedTo'))} | changed {f.get('System.ChangedDate', '')[:10]}"
              f" | iteration {f.get('System.IterationPath', '')}")
        extra = {k.split(".")[-1]: v for k, v in f.items()
                 if k.startswith(("Siemens.", "Custom."))
                 or k in ("System.Tags", "Microsoft.VSTS.Common.Priority", "Microsoft.VSTS.Common.Severity")}
        extra = {k: v for k, v in extra.items() if v not in (None, "", []) and not isinstance(v, dict)}
        if extra:
            print("   " + "; ".join(f"{k}={strip(v)[:60]}" for k, v in extra.items()))
        for k in ("System.Description", "Microsoft.VSTS.TCM.ReproSteps", "Microsoft.VSTS.Common.AcceptanceCriteria"):
            if f.get(k):
                print(f"   {k.split('.')[-1]}: {strip(f[k])[:args.width]}")
        for r in w.get("relations") or []:
            name = r.get("attributes", {}).get("name", r.get("rel"))
            target = r["url"].rsplit("/", 1)[-1] if "/workItems/" in r["url"] else r["url"]
            print(f"   rel {name}: {target}")
        if args.fields:
            for k, v in sorted(f.items()):
                print(f"   . {k} = {strip(person(v) if isinstance(v, dict) else v)[:120]}")
        print()


def cmd_check(_args):
    ok = True
    r = subprocess.run(["klist", "-s"])
    print("kerberos:", "ticket present" if r.returncode == 0 else "NO TICKET - run: kinit z003tnse@AD005.ONEHC.NET")
    ok &= r.returncode == 0
    for tr in TRACKERS:
        try:
            n = len(call(tr, "/_apis/projects?api-version=5.0")["value"])
            print(f"{tr}: ok ({n} projects)")
        except SystemExit as e:
            print(e)
            ok = False
    sys.exit(0 if ok else 1)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("check", help="verify Kerberos ticket and access to all trackers")
    s.set_defaults(fn=cmd_check)

    s = sub.add_parser("search", help="OR-search terms in titles (or descriptions)")
    s.add_argument("terms", nargs="*")
    s.add_argument("-t", "--trackers", default="ado,cv,cts", help="comma list of ado,cv,cts")
    s.add_argument("--desc", action="store_true", help="search System.Description instead of title")
    s.add_argument("--open", action="store_true", help="exclude finished states")
    s.add_argument("--state", help="comma list of states")
    s.add_argument("--type", help="comma list of work item types (default per tracker)")
    s.add_argument("--all-products", action="store_true", help="cv/cts: do not restrict to Product=SiDaNet")
    s.add_argument("--top", type=int, default=200)
    s.add_argument("-v", "--verbose", action="store_true", help="print generated WIQL to stderr")
    s.set_defaults(fn=cmd_search)

    s = sub.add_parser("wiql", help="run raw WIQL (SELECT [System.Id] FROM WorkItems WHERE ...)")
    s.add_argument("tracker", choices=TRACKERS)
    s.add_argument("query")
    s.add_argument("--top", type=int, default=200)
    s.set_defaults(fn=cmd_wiql)

    s = sub.add_parser("show", help="show details and relations of work items")
    s.add_argument("tracker", choices=TRACKERS)
    s.add_argument("ids", nargs="+", help="ids, space or comma separated")
    s.add_argument("--width", type=int, default=800, help="max chars of description text")
    s.add_argument("--fields", action="store_true", help="dump all fields")
    s.set_defaults(fn=cmd_show)

    args = p.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
