#!/usr/bin/env python3
"""Build-time guard: the installer must pack current libraries.

  check-libs.py --packages DIR --client-binary FILE [--seed-libs "name-ver ..."] [--lua FILE]

Fails (exit 1, one line per problem) when
  - a library the installer stages (SEED_LIBS of versions.env) is not the registry's latest version, or the
    registry has a c/waypointmu/* library the installer neither stages nor lists as client built-in;
  - the cairn Lua / JS copies embedded in the client program (its stdlib source.json) differ from the
    registry's latest c/waypointmu/cairn-lua / c/waypointmu/cairn-js: the installer never installs those from the
    repository, so a stale client would mean an update prompt on first start;
  - (--lua) the seed = lines of installer.lua differ from SEED_LIBS.
The registry is the signed waypointmu-packages checkout (index.json, written at publish time)."""
import argparse, json, os, re, sys

BUILT_IN = ("cairn-js", "cairn-lua")
# registry libraries that are not part of the installer's offer on purpose
NOT_OFFERED = {"mudlet-lua", "object-editor"}  # a Lua library nobody installs by default; a world-side package

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--packages", required=True)
    ap.add_argument("--client-binary", required=True)
    ap.add_argument("--seed-libs")
    ap.add_argument("--lua")
    a = ap.parse_args()
    here = os.path.dirname(os.path.abspath(__file__))
    seeds = a.seed_libs
    if seeds is None:
        m = re.search(r'^SEED_LIBS="([^"]*)"', open(os.path.join(here, "..", "versions.env")).read(), re.M)
        seeds = m.group(1) if m else ""
    idx = json.load(open(os.path.join(a.packages, "index.json"), encoding="utf-8"))
    latest = {}
    for it in idx["items"]:
        if it["id"].startswith("c/waypointmu/"):
            latest[it["id"].rsplit("/", 1)[1]] = it["latest"]
    bad = []
    staged = {}
    for nv in seeds.split():
        name, ver = nv.rsplit("-", 1)
        staged[name] = ver
        if name not in latest:
            bad.append("%s is staged but is not in the registry (sequence %s)" % (name, idx.get("sequence")))
        elif latest[name] != ver:
            bad.append("%s: the installer stages %s but the registry's latest is %s (sequence %s): update SEED_LIBS in versions.env" % (name, ver, latest[name], idx.get("sequence")))
    for name in sorted(latest):
        if name not in staged and name not in BUILT_IN and name not in NOT_OFFERED:
            bad.append("%s %s is in the registry but the installer does not stage it" % (name, latest[name]))
    data = open(a.client_binary, "rb").read()
    for lang, name in (("lua", "cairn-lua"), ("js", "cairn-js")):
        m = re.search(rb'"repository": "%s", "commit": "[0-9a-f]+", "version": "([0-9.]+)"' % name.encode(), data)
        if not m:
            bad.append("cannot read the embedded %s version from %s (stdlib source.json not found)" % (name, a.client_binary))
        elif m.group(1).decode() != latest.get(name):
            bad.append("the client embeds %s %s but the registry's latest is %s: the first start would ask for an update (the installer never installs %s from the repository); the client must pin an engine that embeds %s" % (name, m.group(1).decode(), latest.get(name), name, latest.get(name)))
        else:
            print("client embeds %s %s = registry latest" % (name, m.group(1).decode()))
    if a.lua:
        lua = sorted(re.findall(r'seed = "([^"]*)\.mudcpk"', open(a.lua).read()))
        if lua != sorted(seeds.split()):
            bad.append("installer.lua seed = lines differ from SEED_LIBS: %s vs %s" % (" ".join(lua), " ".join(sorted(seeds.split()))))
    if bad:
        print("LIBRARY DRIFT: the installer would not pack current libraries:", file=sys.stderr)
        for b in bad:
            print("  - " + b, file=sys.stderr)
        sys.exit(1)
    print("libraries ok: %d staged at registry latest (sequence %s)" % (len(staged), idx.get("sequence")))

main()
