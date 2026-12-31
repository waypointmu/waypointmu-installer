#!/usr/bin/env python3
"""Build-time guard: the cairn copies inside the client are current.

  check-libs.py --packages DIR --client-binary FILE

Fails (exit 1, one line per problem) when the cairn Lua / JS copies embedded in the client program
(its stdlib source.json) differ from the registry's latest c/waypointmu/cairn-lua / cairn-js: the
installer never installs those from the repository, so a stale client would mean an update prompt on
first start. The registry is the signed packages checkout (index.json, written at publish time).
Which libraries the installer carries is resolve-libs.py's business."""
import argparse, json, os, re, sys

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--packages", required=True)
    ap.add_argument("--client-binary", required=True)
    a = ap.parse_args()
    idx = json.load(open(os.path.join(a.packages, "index.json"), encoding="utf-8"))
    latest = {}
    for it in idx["items"]:
        if it["id"].startswith("c/waypointmu/"):
            latest[it["id"].rsplit("/", 1)[1]] = it["latest"]
    bad = []
    data = open(a.client_binary, "rb").read()
    for lang, name in (("lua", "cairn-lua"), ("js", "cairn-js")):
        m = re.search(rb'"repository": "%s", "commit": "[0-9a-f]+", "version": "([0-9.]+)"' % name.encode(), data)
        if not m:
            bad.append("cannot read the embedded %s version from %s (stdlib source.json not found)" % (name, a.client_binary))
        elif m.group(1).decode() != latest.get(name):
            bad.append("the client embeds %s %s but the registry's latest is %s: the first start would ask for an update (the installer never installs %s from the repository); the client must pin an engine that embeds %s" % (name, m.group(1).decode(), latest.get(name), name, latest.get(name)))
        else:
            print("client embeds %s %s = registry latest" % (name, m.group(1).decode()))
    if bad:
        print("LIBRARY DRIFT: the installer would not pack current libraries:", file=sys.stderr)
        for b in bad:
            print("  - " + b, file=sys.stderr)
        sys.exit(1)

main()
