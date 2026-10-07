"""Pull App Store Analytics (Analytics Reports API) for every app on the account
and write a summary + daily table to analytics/out/metrics.json.

Usage: python3 analytics/pull.py [days]   (default 30)

Uses the ONGOING report requests that already exist for each app. Apple drops
rows under 5 users and adds noise, so small apps undercount. A day's data is
final about two days after the date.
"""
import csv
import gzip
import io
import json
import sys
import urllib.parse
import urllib.request
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import asc  # noqa: E402

DAYS = int(sys.argv[1]) if len(sys.argv) > 1 else 30
SINCE = (date.today() - timedelta(days=DAYS)).isoformat()
OUT = Path(__file__).resolve().parent / "out"

REPORTS = [
    "App Downloads Standard",
    "App Store Discovery and Engagement Standard",
    "App Sessions Standard",
    "App Store Installation and Deletion Standard",
    "App Store Purchases Standard",
    "App Store Subscription Event Report Standard",
]
METRICS = ["impressions", "page_views", "first_downloads", "redownloads", "sessions",
           "deletions", "purchases", "proceeds_usd", "trial_starts", "paid_starts", "cancellations"]


def paged(path):
    while path:
        d = asc.call("GET", path)
        yield from d["data"]
        path = d.get("links", {}).get("next")


def rows(report_id):
    """Every row of every DAILY instance on or after SINCE."""
    insts = [i for i in paged(f"/v1/analyticsReports/{report_id}/instances?filter[granularity]=DAILY&limit=200")
             if i["attributes"]["processingDate"] >= SINCE]

    def fetch(inst):
        out = []
        for seg in paged(f"/v1/analyticsReportInstances/{inst['id']}/segments"):
            raw = gzip.decompress(urllib.request.urlopen(seg["attributes"]["url"], timeout=60).read()).decode()
            out.extend(csv.DictReader(io.StringIO(raw), delimiter="\t"))
        return out

    with ThreadPoolExecutor(8) as pool:
        for chunk in pool.map(fetch, insts):
            yield from chunk


def num(v):
    try:
        return float(v or 0)
    except ValueError:
        return 0.0


def add(day, name, row, daily):
    d = row.get("Date") or row.get("Event Date") or ""
    if d < SINCE:
        return
    t = daily[d]
    if name == "App Downloads Standard":
        kind = row.get("Download Type", "")
        if kind == "First-time download":
            t["first_downloads"] += num(row["Counts"])
        elif kind in ("Redownload", "Restore"):
            t["redownloads"] += num(row["Counts"])
    elif name == "App Store Discovery and Engagement Standard":
        ev = row.get("Event", "")
        if ev == "Impression":
            t["impressions"] += num(row["Counts"])
        elif ev == "Page view":
            t["page_views"] += num(row["Counts"])
    elif name == "App Sessions Standard":
        t["sessions"] += num(row.get("Sessions"))
    elif name == "App Store Installation and Deletion Standard":
        if row.get("Event") == "Delete":
            t["deletions"] += num(row["Counts"])
    elif name == "App Store Purchases Standard":
        t["purchases"] += num(row.get("Purchases"))
        t["proceeds_usd"] += num(row.get("Proceeds in USD"))
    elif name == "App Store Subscription Event Report Standard":
        # Event Group values seen: Offer start, Paid subscription from offer,
        # Paid subscription, Renewal, Voluntary churn, Enter billing issue.
        group = (row.get("Event Group") or "").lower()
        ev = (row.get("Event Name") or "").lower()
        n = num(row.get("Counts"))
        if group == "offer start" and "trial" in ev:
            t["trial_starts"] += n
        elif group.startswith("paid subscription"):
            t["paid_starts"] += n
        elif group == "voluntary churn":
            t["cancellations"] += n


def main():
    apps = [(a["id"], a["attributes"]["name"]) for a in paged("/v1/apps?limit=200&fields[apps]=name")]
    result = {"since": SINCE, "until": date.today().isoformat(), "apps": []}
    for aid, name in apps:
        reqs = list(paged(f"/v1/apps/{aid}/analyticsReportRequests?filter[accessType]=ONGOING"))
        daily = defaultdict(lambda: dict.fromkeys(METRICS, 0.0))
        if reqs:
            for rname in REPORTS:
                found = list(paged(f"/v1/analyticsReportRequests/{reqs[0]['id']}/reports?filter[name]={urllib.parse.quote(rname)}"))
                if found:
                    for row in rows(found[0]["id"]):
                        add(None, rname, row, daily)
        totals = dict.fromkeys(METRICS, 0.0)
        for t in daily.values():
            for k in METRICS:
                totals[k] += t[k]
        result["apps"].append({"id": aid, "name": name, "totals": totals,
                               "daily": {d: daily[d] for d in sorted(daily)}})
        print(f"{name[:38]:38} " + " ".join(f"{k}={int(v) if k != 'proceeds_usd' else round(v, 2)}"
                                             for k, v in totals.items()), flush=True)
    OUT.mkdir(exist_ok=True)
    (OUT / "metrics.json").write_text(json.dumps(result, indent=1))


if __name__ == "__main__":
    main()
