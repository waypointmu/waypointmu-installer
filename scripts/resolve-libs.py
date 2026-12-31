#!/usr/bin/env python3
"""Which signed libraries the installer carries. Nothing here or in this repository lists them.

  resolve-libs.py --packages DIR --gmcpkg FILE --root FILE --wpmu-tag TAG --client-tag TAG --out DIR [--lua FILE]

The names are the clients' own, read from their sources at the tags being packaged:
  terminal  wpmu's scripts/package.sh (what it puts beside the program)
  desktop   waypointmu-client's Makefile, SHIPPED_NAMES
The minimum versions are their libNeeds (the desktop's is in the core its go.mod pins). Each name is
then resolved by gmcpkg, as that client at that version would: the newest release in the registry
checkout that is signed, fits the client and satisfies the minimum, with what it requires. A name
with no such release stops the build.

Writes DIR/<name>-<version>.mudcpk and DIR/libs.json; --lua fills the SEEDS table of a copy of installer.lua.
WPMU_SRC, CLIENT_SRC and CORE_SRC name local checkouts to read instead of fetching."""
import argparse, json, os, re, shutil, subprocess, sys, tempfile, zipfile

# compiled into the clients: a package may require them, and no installer carries or fetches them
BUILT_IN = ("cairn-js", "cairn-lua")
MARK = "local SEEDS = {} -- filled by scripts/resolve-libs.py"


def die(msg):
    print("resolve-libs: " + msg, file=sys.stderr)
    sys.exit(1)


def read(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as f:
        return f.read()


def checkout(env, repo, tag, tmp):
    if os.environ.get(env):
        return os.environ[env]
    d = os.path.join(tmp, repo.split("/")[1])
    r = subprocess.run(["gh", "repo", "clone", repo, d, "--", "--quiet", "--depth", "1", "--branch", tag],
                       capture_output=True, text=True, encoding="utf-8")
    if r.returncode != 0:
        die("cannot fetch %s at %s: %s" % (repo, tag, r.stderr.strip()))
    return d


def core_of(src):
    if os.environ.get("CORE_SRC"):
        return os.environ["CORE_SRC"]
    r = subprocess.run(["go", "mod", "download", "-json", "github.com/waypointmu/waypointmu"], cwd=src,
                       env=dict(os.environ, GOWORK="off"), capture_output=True, text=True, encoding="utf-8")
    if r.returncode != 0:
        die("cannot fetch the core %s pins: %s" % (src, (r.stderr or r.stdout).strip()))
    return json.loads(r.stdout)["Dir"]


def go_sources(*dirs):
    out = []
    for d in dirs:
        for base, _, files in os.walk(d):
            out += [read(base, f) for f in sorted(files) if f.endswith(".go") and not f.endswith("_test.go")]
    return "\n".join(out)


def minimums(listing, sources):
    """name -> version range, from a libNeeds list; the constants it names are looked up in sources."""
    m = re.search(r"var libNeeds = \[\]pkg\.Need\{\n(.*?)\n\}", listing, re.S)
    if not m:
        die("no libNeeds list")

    def value(expr):
        out = ""
        for part in expr.split("+"):
            part = part.strip()
            if part.startswith('"'):
                out += part.strip('"')
                continue
            found = set(re.findall(r'\b%s\s*=\s*"([^"]*)"' % part.split(".")[-1], sources))
            if len(found) != 1:
                die("libNeeds names %s, which has no single value in the sources" % part)
            out += found.pop()
        return out

    needs = {}
    for ident, rng in re.findall(r"\{ID:\s*([\w.]+),\s*Range:\s*([^,}]+)", m.group(1)):
        needs[value(ident)] = value(rng)
    return needs


def wpmu_declares(src, core):
    m = re.search(r'scripts/shipped\.sh "[^"]*" (.*(?:\\\n.*)*)', read(src, "scripts", "package.sh"))
    if not m:
        die("wpmu's scripts/package.sh has no shipped.sh line")
    names = m.group(1).replace("\\\n", " ").split()
    listing = read(src, "internal", "client", "libs.go")
    return names, minimums(listing, go_sources(os.path.join(src, "internal", "client"), os.path.join(core, "lang", "tf", "boot")))


def client_declares(src, core):
    m = re.search(r"^SHIPPED_NAMES\s*\?=\s*(.*)$", read(src, "Makefile"), re.M)
    if not m:
        die("the client's Makefile has no SHIPPED_NAMES")
    engine = os.path.join(core, "app", "engine")
    return m.group(1).split(), minimums(read(engine, "libs.go"), go_sources(engine, os.path.join(core, "lang", "tf", "boot")))


def resolve(a, names, needs, version, data):
    """name -> (version, archive path) for these names and everything they require."""
    base = re.match(r"v?(\d+\.\d+\.\d+)", version).group(1)
    host = ["-data", data, "-root", a.root, "-platform", "waypointmu-client", "-platform-version", base,
            "-lang", "lua,js,tf", "-contained", "lua,js", "-yes", "-run"]

    def gmcpkg(*args):
        r = subprocess.run([a.gmcpkg, *args, *host, "-json"], capture_output=True, text=True, encoding="utf-8")
        try:
            res = json.loads(r.stdout)
        except ValueError:
            die("gmcpkg %s: %s" % (" ".join(args), (r.stderr or r.stdout).strip()))
        if not res.get("ok"):
            die("gmcpkg %s: %s (client %s)" % (" ".join(args), res.get("error", {}).get("message"), base))
        return res.get("result") or []

    gmcpkg("source", "add", "main", os.path.abspath(a.packages), "-trust")
    got = {}
    # names with a minimum first, so that a requirement of another cannot have settled them lower
    for name in sorted(names, key=lambda n: n not in needs):
        args = ["install", "c/waypointmu/" + name, "-no-activate"]
        if name in needs:
            args += ["-version", needs[name]]
        for item in gmcpkg(*args):
            got[item["id"].rsplit("/", 1)[1]] = (item["version"], os.path.join(data, item["dir"], "package"))
    missing = [n for n in names if n not in got]
    if missing:
        die("no release for " + ", ".join(missing))
    return got


def lua(s):
    return json.dumps(s, ensure_ascii=False)  # a JSON string without control characters reads the same in Lua


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("packages", "gmcpkg", "root", "wpmu-tag", "client-tag", "out"):
        ap.add_argument("--" + name, required=True)
    ap.add_argument("--lua")
    a = ap.parse_args()
    shutil.rmtree(a.out, ignore_errors=True)
    os.makedirs(a.out)
    tmp = tempfile.mkdtemp()
    try:
        wsrc = checkout("WPMU_SRC", "waypointmu/wpmu", a.wpmu_tag, tmp)
        csrc = checkout("CLIENT_SRC", "waypointmu/waypointmu-client", a.client_tag, tmp)
        tnames, tneeds = wpmu_declares(wsrc, core_of(wsrc))
        cnames, cneeds = client_declares(csrc, core_of(csrc))
        term = resolve(a, tnames, tneeds, a.wpmu_tag, os.path.join(tmp, "tui"))
        desk = resolve(a, cnames, cneeds, a.client_tag, os.path.join(tmp, "gui"))
        libs = []
        for name in sorted((set(term) | set(desk)) - set(BUILT_IN)):
            if name in term and name in desk and term[name][0] != desk[name][0]:
                die("%s resolves to %s for wpmu and %s for the desktop client" % (name, term[name][0], desk[name][0]))
            version, archive = term.get(name) or desk[name]
            file = "%s-%s.mudcpk" % (name, version)
            shutil.copy(archive, os.path.join(a.out, file))
            os.chmod(os.path.join(a.out, file), 0o644)
            r = subprocess.run([a.gmcpkg, "verify", "-root", a.root, os.path.join(a.out, file)], capture_output=True, text=True, encoding="utf-8")
            if r.returncode != 0:
                die("%s does not verify: %s" % (file, (r.stderr or r.stdout).strip()))
            with zipfile.ZipFile(os.path.join(a.out, file)) as z:
                mp = json.loads(z.read("mudpackage.json").decode("utf-8"))
            libs.append({"name": name, "version": version, "file": file, "title": mp.get("title") or name,
                         "description": " ".join(mp.get("description", "").split()),
                         "requires": sorted(n for n in (q["id"].rsplit("/", 1)[1] for q in mp.get("requires", [])) if n not in BUILT_IN),
                         "tui": name in term, "required": name in tnames})
    finally:
        # (a git checkout holds read-only files, which Windows will not delete: leave what cannot go)
        shutil.rmtree(tmp, ignore_errors=True)
    for l in libs:
        missing = [q for q in l["requires"] if q not in [x["name"] for x in libs]]
        if missing:
            die("%s requires %s, which no client brings" % (l["name"], ", ".join(missing)))
        print("%-22s %-8s %s" % (l["name"], l["version"], "both clients" if l["tui"] else "desktop"))
    with open(os.path.join(a.out, "libs.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(libs, f, indent=2)
    if a.lua:
        text = read(a.lua)
        if text.count(MARK) != 1:
            die("%s has no SEEDS line" % a.lua)
        rows = "".join(
            "  { name = %s, version = %s, seed = %s, title = %s, desc = %s,\n    requires = { %s }, tui = %s, required = %s },\n"
            % (lua(l["name"]), lua(l["version"]), lua(l["file"]), lua(l["title"]), lua(l["description"]),
               ", ".join(lua(q) for q in l["requires"]), str(l["tui"]).lower(), str(l["required"]).lower())
            for l in libs)
        with open(a.lua, "w", encoding="utf-8", newline="\n") as f:
            f.write(text.replace(MARK, "local SEEDS = {\n" + rows + "}"))


main()
