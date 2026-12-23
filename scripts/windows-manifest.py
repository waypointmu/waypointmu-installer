#!/usr/bin/env python3
"""WayPointMU Windows installer: resolve inputs, write the release manifest and the WiX includes generated from it.

Runs on macOS, Linux and Windows CI (python3 only; needs gh, 7z and, for `fetch`, go + git). Subcommands, in build order:

  fetch     versions.env + the client's GitHub release + the signed registry checkout -> WORK/waypointmu-client.exe,
            WORK/libs/*.mudcpk (each verified with gmcpkg), WORK/inputs.json, WORK/libs.tsv, WORK/build.env
  theme     WORK/gen/{thm.xml,thm.wxl,license.rtf,side.png,...}: the WixStdBA theme for this manifest's libraries
  manifest  WORK/msi/*.msi (built from the above) + the WebView2 bootstrapper -> OUT/manifest.json and
            WORK/gen/{manifest-defines,manifest-vars,manifest-chain}.wxi, so the bundle bakes exactly what ships
  check     compares an existing manifest.json with the files it names (used after the bundle is built)

Nothing about a version, URL or hash is typed in by hand anywhere: they come from versions.env, the release, the registry
archives and the MSI files themselves. See docs/windows/REQUIREMENTS.md section 10 for the manifest schema.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import uuid
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
WIX_DIR = os.path.join(ROOT, "packages", "windows-wix")
SCHEMA = 1
CLIENT_REPO = "waypointmu/waypointmu-client"
REGISTRY_REPO = "waypointmu/waypointmu-packages"
INSTALLER_REPO = "waypointmu/waypointmu-installer"
# Microsoft's Evergreen bootstrapper (a ~1.7 MB stub that itself downloads the current runtime). The fwlink always serves
# the newest stub, so its hash drifts: it is therefore fetched at BUILD time and carried inside the bundle (never
# downloaded by Burn at install time against a pinned hash).
WEBVIEW2_URL = "https://go.microsoft.com/fwlink/p/?LinkId=2124703"
# fixed namespace: library UpgradeCodes are uuid5(NS, "waypointmu-library:" + name), so they never change
UPGRADE_NS = uuid.UUID("5d3f6a0e-8e0b-4e57-9a63-0f8f9a1b7c21")


def die(msg):
    print("windows-manifest: " + msg, file=sys.stderr)
    sys.exit(1)


def run(cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        die("%s failed: %s" % (" ".join(cmd), (r.stderr or r.stdout).strip()))
    return r.stdout


def hashes(path):
    a, b = hashlib.sha256(), hashlib.sha512()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            a.update(chunk)
            b.update(chunk)
    return a.hexdigest(), b.hexdigest(), os.path.getsize(path)


def sha256_of(path):
    return hashes(path)[0]


def read_env(path):
    out = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def split_name_version(s):
    m = re.match(r"^(.+)-(\d+\.\d+\.\d+.*)$", s)
    if not m:
        die("'%s' is not name-version" % s)
    return m.group(1), m.group(2)


def numeric_version(v):
    """0.4.5-beta.3 -> 0.4.5.3 ; 0.4.5-rc.1 -> 0.4.5.20001 ; 0.4.5 -> 0.4.5.65535 (a release sorts above its prereleases).
    Four parts, each <= 65535: what Burn and Windows Installer accept. (Windows Installer itself compares only the first
    three, so the MSIs set AllowSameVersionUpgrades.)"""
    m = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:-([A-Za-z]+)\.?(\d+))?$", v)
    if not m:
        die("version '%s' is not like 0.4.5 or 0.4.5-beta.3" % v)
    a, b, c, pre, n = m.groups()
    if pre is None:
        d = 65535
    elif pre == "beta":
        d = int(n)
    elif pre == "rc":
        d = 20000 + int(n)
    else:
        die("prerelease '%s' is not beta or rc" % pre)
    if max(int(a), int(b), int(c), d) > 65535:
        die("version '%s' has a part above 65535" % v)
    return "%s.%s.%s.%d" % (a, b, c, d)


def caret_ok(have, spec):
    """have 'x.y.z' satisfies spec '^x.y.z' (npm caret) or '*' or an exact version."""
    def t(s):
        return tuple(int(p) for p in re.match(r"(\d+)\.(\d+)\.(\d+)", s).groups())
    if spec in ("", "*"):
        return True
    if not spec.startswith("^"):
        return t(have) == t(spec)
    lo = t(spec[1:])
    h = t(have)
    if lo[0] > 0:
        hi = (lo[0] + 1, 0, 0)
    elif lo[1] > 0:
        hi = (0, lo[1] + 1, 0)
    else:
        hi = (0, 0, lo[2] + 1)
    return lo <= h < hi


def ident(s):
    return re.sub(r"[^A-Za-z0-9_]", "_", s)


def xml_attr(s):
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;"))


# ---------------------------------------------------------------- fetch

def find_7z():
    for n in ("7z", "7zz", "7za"):
        p = shutil.which(n)
        if p:
            return p
    for p in (r"C:\Program Files\7-Zip\7z.exe", r"C:\Program Files (x86)\7-Zip\7z.exe"):
        if os.path.exists(p):
            return p
    die("7z is needed to unpack the client's Windows setup (apt-get install p7zip-full; brew install p7zip; choco install 7zip)")


def gh_download(repo, tag, pattern, dest):
    os.makedirs(dest, exist_ok=True)
    run(["gh", "release", "download", tag, "-R", repo, "-D", dest, "-p", pattern, "--clobber"])


def verify_release_asset(repo, tag, dest, name):
    """check dest/name against the release's SHA256SUMS or, without one, the digest GitHub recorded for the asset"""
    got = sha256_of(os.path.join(dest, name))
    sums = subprocess.run(["gh", "release", "download", tag, "-R", repo, "-D", dest, "-p", "SHA256SUMS", "--clobber"],
                          capture_output=True, text=True)
    want = None
    if sums.returncode == 0:
        for line in open(os.path.join(dest, "SHA256SUMS"), encoding="utf-8"):
            parts = line.split()
            if len(parts) == 2 and parts[1].lstrip("*") == name:
                want = parts[0]
    else:
        out = run(["gh", "api", "repos/%s/releases/tags/%s" % (repo, tag), "--jq",
                   '.assets[] | select(.name=="%s") | .digest' % name]).strip()
        want = out.replace("sha256:", "") or None
    if not want:
        die("no published checksum for %s in %s %s" % (name, repo, tag))
    if want.lower() != got:
        die("checksum mismatch for %s: published %s, downloaded %s" % (name, want, got))
    return got


def cmd_fetch(a):
    env = read_env(os.path.join(ROOT, "versions.env"))
    for k in ("CLIENT_TAG", "SEED_LIBS", "GMCPKG_REF"):
        if not env.get(k):
            die("%s is empty in versions.env" % k)
    work = os.path.abspath(a.work)
    shutil.rmtree(work, ignore_errors=True)
    for d in ("dl", "libs", "gen", "msi"):
        os.makedirs(os.path.join(work, d))
    if not shutil.which("gh"):
        die("gh is needed (GH_TOKEN set)")
    tag = env["CLIENT_TAG"]
    cv = tag.lstrip("v")
    iv = env.get("INSTALLER_VERSION") or cv

    # --- the client's Windows program
    bare = "WaypointMU-%s-windows-amd64.exe" % cv
    setup = "WaypointMU-%s-windows-amd64-setup.exe" % cv
    names = run(["gh", "release", "view", tag, "-R", CLIENT_REPO, "--json", "assets", "--jq", ".assets[].name"]).split()
    exe = os.path.join(work, "waypointmu-client.exe")
    dl = os.path.join(work, "dl", "client")
    if bare in names:
        gh_download(CLIENT_REPO, tag, bare, dl)
        asset = bare
        verify_release_asset(CLIENT_REPO, tag, dl, asset)
        shutil.copy(os.path.join(dl, bare), exe)
    elif setup in names:
        # the client's CI publishes only the Wails setup; the program is inside it as WaypointMU.exe
        print("no bare %s in the release; taking the program out of %s" % (bare, setup))
        gh_download(CLIENT_REPO, tag, setup, dl)
        asset = setup
        verify_release_asset(CLIENT_REPO, tag, dl, asset)
        un = os.path.join(work, "dl", "unpack")
        os.makedirs(un)
        run([find_7z(), "x", "-y", "-o" + un, os.path.join(dl, setup), "WaypointMU.exe"])
        shutil.copy(os.path.join(un, "WaypointMU.exe"), exe)
    else:
        die("release %s of %s has neither %s nor %s (it has: %s)" % (tag, CLIENT_REPO, bare, setup, " ".join(names)))
    with open(exe, "rb") as f:
        if f.read(2) != b"MZ":
            die("%s is not a Windows program" % exe)
    if os.path.getsize(exe) < 1000000:
        die("%s is too small to be the client" % exe)
    client_exe_sha = sha256_of(exe)

    # --- libraries: from the signed registry checkout, each verified with gmcpkg against the trust root
    pkgs = os.path.abspath(a.packages)
    root = os.path.join(pkgs, "root", "1.json")
    if not os.path.isfile(root):
        die("no trust root at " + root)
    pinned = os.path.join(ROOT, "packages", "WayPointMU", "trust", "gmcp-root-1.json")
    if os.path.isfile(pinned) and open(root, "rb").read() != open(pinned, "rb").read():
        die("the registry's root/1.json differs from packages/WayPointMU/trust/gmcp-root-1.json")
    commit = run(["git", "-C", pkgs, "rev-parse", "HEAD"]).strip()
    gmcpkg = a.gmcpkg or build_gmcpkg(env["GMCPKG_REF"], os.path.abspath(a.gmcpkg_src), work)

    meta = json.load(open(os.path.join(WIX_DIR, "components.json"), encoding="utf-8"))["libraries"]
    libs = []
    for nv in env["SEED_LIBS"].split():
        name, ver = split_name_version(nv)
        src = os.path.join(pkgs, "packages", nv + ".mudcpk")
        if not os.path.isfile(src):
            die("%s is not in %s/packages (is the registry checkout at the sequence that published it?)" % (nv, pkgs))
        r = subprocess.run([gmcpkg, "verify", "-root", root, src], capture_output=True, text=True)
        if r.returncode != 0:
            die("%s does not verify against the root: %s" % (nv, (r.stderr or r.stdout).strip()))
        with zipfile.ZipFile(src) as z:
            mp = json.loads(z.read("mudpackage.json").decode("utf-8"))
        if mp.get("version") != ver:
            die("%s: mudpackage.json says version %s" % (nv, mp.get("version")))
        shutil.copy(src, os.path.join(work, "libs", nv + ".mudcpk"))
        reqs = [(r["id"].split("/")[-1], r.get("version", "*")) for r in mp.get("requires", [])]
        m = meta.get(name, {})
        libs.append({
            "id": name, "version": ver, "file": nv + ".mudcpk", "title": mp.get("title") or name,
            "description": mp.get("description", ""), "sha256": sha256_of(src),
            "requires_spec": reqs, "group": m.get("group", "Other"),
            "required": bool(m.get("required", False)),
            "default_on": bool(m.get("default_on", False)) or bool(m.get("required", False)),
            "upgrade_code": str(uuid.uuid5(UPGRADE_NS, "waypointmu-library:" + name)).upper(),
            "registry_url": "https://raw.githubusercontent.com/%s/%s/packages/%s.mudcpk" % (REGISTRY_REPO, commit, nv),
        })
    ids = {l["id"]: l for l in libs}
    for l in libs:
        l["requires"] = []
        for rid, spec in l["requires_spec"]:
            if rid not in ids:
                die("%s requires %s, which is not in SEED_LIBS" % (l["id"], rid))
            if not caret_ok(ids[rid]["version"], spec):
                die("%s requires %s %s but SEED_LIBS has %s" % (l["id"], rid, spec, ids[rid]["version"]))
            l["requires"].append(rid)
        del l["requires_spec"]
    # a required library may only need required libraries (a required node cannot depend on an optional one)
    for l in libs:
        if l["required"]:
            for rid in l["requires"]:
                if not ids[rid]["required"]:
                    die("%s is required but needs the optional %s" % (l["id"], rid))
    detect_cycles(libs)

    inputs = {
        "installer_version": iv, "bundle_version": numeric_version(iv),
        "client": {"tag": tag, "version": cv, "msi_version": numeric_version(cv), "asset": asset,
                   "asset_sha256": verify_release_asset(CLIENT_REPO, tag, dl, asset), "exe": "waypointmu-client.exe",
                   "exe_sha256": client_exe_sha},
        "registry": {"repo": REGISTRY_REPO, "commit": commit},
        "libraries": libs,
    }
    json.dump(inputs, open(os.path.join(work, "inputs.json"), "w"), indent=2)
    with open(os.path.join(work, "libs.tsv"), "w", encoding="utf-8", newline="\n") as f:
        for l in libs:
            f.write("\t".join([l["id"], l["version"], l["file"], l["upgrade_code"], l["title"]]) + "\n")
    with open(os.path.join(work, "build.env"), "w", encoding="utf-8", newline="\n") as f:
        f.write("INSTALLER_VERSION=%s\nBUNDLE_VERSION=%s\nCLIENT_VERSION=%s\nCLIENT_MSI_VERSION=%s\n" % (
            iv, inputs["bundle_version"], cv, inputs["client"]["msi_version"]))
    print("fetched client %s and %d libraries into %s" % (tag, len(libs), work))


def build_gmcpkg(ref, src, work):
    if not shutil.which("go"):
        die("go is needed (to build gmcpkg, which checks the libraries' signatures) or pass --gmcpkg")
    head = run(["git", "-C", src, "rev-parse", "HEAD"]).strip()
    if head != ref:
        die("%s is at %s, versions.env GMCPKG_REF is %s" % (src, head, ref))
    out = os.path.join(work, "gmcpkg-host" + (".exe" if os.name == "nt" else ""))
    env = dict(os.environ, GOWORK="off", CGO_ENABLED="0")
    r = subprocess.run(["go", "build", "-trimpath", "-o", out, "./cmd/gmcpkg"], cwd=src, env=env,
                       capture_output=True, text=True)
    if r.returncode != 0:
        die("go build gmcpkg: " + r.stderr.strip())
    return out


def detect_cycles(libs):
    ids = {l["id"]: l for l in libs}
    state = {}

    def visit(i, path):
        if state.get(i) == 2:
            return
        if state.get(i) == 1:
            die("dependency cycle: " + " -> ".join(path + [i]))
        state[i] = 1
        for r in ids[i]["requires"]:
            visit(r, path + [i])
        state[i] = 2
    for i in ids:
        visit(i, [])


def closure_dependents(libs):
    """for each library id: the ids that need it, directly or not, plus itself (selecting any of them installs it)"""
    ids = {l["id"]: l for l in libs}
    need = {}

    def all_requires(i, seen):
        for r in ids[i]["requires"]:
            if r not in seen:
                seen.add(r)
                all_requires(r, seen)
        return seen
    for l in libs:
        need[l["id"]] = all_requires(l["id"], set())
    dep = {i: {i} for i in ids}
    for i, rs in need.items():
        for r in rs:
            dep[r].add(i)
    return dep


# ---------------------------------------------------------------- theme

def license_rtf(path):
    text = open(os.path.join(ROOT, "LICENSE"), encoding="utf-8").read()
    out = [r"{\rtf1\ansi\deff0{\fonttbl{\f0\fmodern Consolas;}}{\colortbl;\red20\green22\blue26;}\viewkind4\uc1\pard\cf1\f0\fs17 "]
    for line in text.splitlines():
        esc = ""
        for ch in line:
            if ch in "\\{}":
                esc += "\\" + ch
            elif ord(ch) > 126:
                esc += "\\u%d?" % ord(ch)
            else:
                esc += ch
        out.append(esc + r"\par ")
    out.append("}")
    with open(path, "w", encoding="ascii", newline="\r\n") as f:
        f.write("\n".join(out))


def cmd_theme(a):
    work = os.path.abspath(a.work)
    inputs = json.load(open(os.path.join(work, "inputs.json")))
    gen = os.path.join(work, "gen")
    os.makedirs(gen, exist_ok=True)
    libs = inputs["libraries"]
    ids = {l["id"]: l for l in libs}
    boxes, y = [], 254
    for l in libs:
        if l["required"]:
            continue
        label = "%s %s" % (l["title"], l["version"])
        if l["requires"]:
            label += "  (needs " + ", ".join(ids[r]["title"] for r in l["requires"]) + ")"
        boxes.append('            <Checkbox Name="OPT_%s" X="226" Y="%d" Width="-16" Height="18" TabStop="yes" FontId="0">%s</Checkbox>'
                     % (ident(l["id"]), y, xml_attr(label).replace("&quot;", '"')))
        y += 19
    if y > 540 - 60:
        die("too many optional libraries for the options page (%d); the custom bootstrapper replaces this page" % len(boxes))
    tpl = open(os.path.join(WIX_DIR, "theme", "thm.xml.in"), encoding="utf-8").read()
    open(os.path.join(gen, "thm.xml"), "w", encoding="utf-8", newline="\n").write(
        tpl.replace("@@LIBRARY_CHECKBOXES@@", "\n".join(boxes)))
    shutil.copy(os.path.join(WIX_DIR, "theme", "thm.wxl"), gen)
    for img in ("side.png", "logo.png", "rule.png"):
        shutil.copy(os.path.join(WIX_DIR, "theme", "images", img), gen)
    license_rtf(os.path.join(gen, "license.rtf"))
    print("theme written to", gen)


# ---------------------------------------------------------------- manifest

def fetch_webview2(work, override):
    if override:
        return os.path.abspath(override)
    dest = os.path.join(work, "dl", "MicrosoftEdgeWebview2Setup.exe")
    if os.path.isfile(dest):
        return dest  # one copy per build, so the online, offline and QA bundles all carry the same bytes
    req = urllib.request.Request(WEBVIEW2_URL, headers={"User-Agent": "waypointmu-installer-build"})
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f)
    with open(dest, "rb") as f:
        if f.read(2) != b"MZ":
            die("the WebView2 download is not a Windows program")
    check_microsoft_signature(dest)
    return dest


def check_microsoft_signature(path):
    """on Windows (the CI runner) the stub must carry a valid Microsoft Authenticode signature; elsewhere it cannot be checked"""
    if os.name != "nt":
        print("note: Authenticode of %s not checked (not Windows)" % os.path.basename(path))
        return
    ps = ("$s = Get-AuthenticodeSignature -LiteralPath '%s'; "
          "if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch 'Microsoft') "
          "{ Write-Error ('bad signature: ' + $s.Status + ' ' + $s.SignerCertificate.Subject); exit 1 }" % path.replace("'", "''"))
    r = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", ps], capture_output=True, text=True)
    if r.returncode != 0:
        die("the WebView2 bootstrapper is not validly signed by Microsoft: " + (r.stderr or r.stdout).strip())
    print("WebView2 bootstrapper: valid Microsoft Authenticode signature")


def cmd_manifest(a):
    work = os.path.abspath(a.work)
    inputs = json.load(open(os.path.join(work, "inputs.json")))
    libs = inputs["libraries"]
    cv, iv = inputs["client"]["version"], inputs["installer_version"]
    base = a.base_url.rstrip("/")
    msi = os.path.join(work, "msi")
    gen = os.path.join(work, "gen")
    embed = getattr(a, "embed", False)
    variant = getattr(a, "variant", None)
    if variant:
        # a second ONLINE bundle for QA: same chain, but the download URLs start at --base-url (for example a test host on
        # the machine under test). Its includes go to gen-<variant>; its manifest to --out. Never the released one.
        shutil.rmtree(gen + "-" + variant, ignore_errors=True)
        shutil.copytree(gen, gen + "-" + variant)
        gen = gen + "-" + variant
    if embed:
        # the OFFLINE variant: same theme and variables, but every package is carried inside the bundle (Compressed="yes",
        # no DownloadUrl), so installing it needs no network. Its includes go to gen-offline; the manifest goes to a
        # scratch folder and is NOT the released one.
        shutil.rmtree(gen + "-offline", ignore_errors=True)
        shutil.copytree(gen, gen + "-offline")
        gen = gen + "-offline"
    os.makedirs(gen, exist_ok=True)
    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)

    def entry(cid, kind, title, version, fname, path, **kw):
        s256, s512, size = hashes(path)
        e = {"id": cid, "kind": kind, "title": title, "version": version, "url": "%s/%s" % (base, fname),
             "file": fname, "sha256": s256, "sha512": s512, "size": size}
        e.update(kw)
        return e

    comps = []
    cfile = "WayPointMU-Client-%s.msi" % cv
    cpath = os.path.join(msi, cfile)
    if not os.path.isfile(cpath):
        die("missing " + cpath)
    comps.append(entry("client", "client", "WayPointMU Client", cv, cfile, cpath, requires=[], default_on=True, required=True,
                       source={"release": "%s %s" % (CLIENT_REPO, inputs["client"]["tag"]),
                               "asset": inputs["client"]["asset"], "asset_sha256": inputs["client"]["asset_sha256"],
                               "exe_sha256": inputs["client"]["exe_sha256"]}))
    for l in libs:
        fname = "lib-%s-%s.msi" % (l["id"], l["version"])
        p = os.path.join(msi, fname)
        if not os.path.isfile(p):
            die("missing " + p)
        comps.append(entry(l["id"], "library", l["title"], l["version"], fname, p, requires=l["requires"],
                           default_on=l["default_on"], required=l["required"], group=l["group"],
                           description=l["description"],
                           package={"file": l["file"], "sha256": l["sha256"], "registry_url": l["registry_url"],
                                    "registry_commit": inputs["registry"]["commit"]}))
    wv = fetch_webview2(work, a.webview2_file)
    s256, s512, size = hashes(wv)
    wvc = {"id": "webview2", "kind": "prerequisite", "title": "Microsoft Edge WebView2 Runtime", "version": "evergreen",
           "source_url": WEBVIEW2_URL, "file": "MicrosoftEdgeWebview2Setup.exe", "sha256": s256, "sha512": s512, "size": size,
           "embedded": True, "requires": [], "default_on": True, "required": True, "install_only_if_missing": True,
           "note": "Microsoft's Evergreen bootstrapper stub, fetched at build time and carried inside the bundle (its hash "
                   "is of that copy). Run only if the runtime is missing; it downloads the current runtime from Microsoft."}
    comps.append(wvc)

    manifest = {
        "schema": SCHEMA,
        "installer": {"version": iv, "bundle_version": inputs["bundle_version"]},
        "generated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "generated_by": "scripts/windows-manifest.py",
        "base_url": base,
        "components": comps,
    }
    json.dump(manifest, open(os.path.join(out, "manifest.json"), "w"), indent=2)
    open(os.path.join(out, "manifest.json"), "a").write("\n")

    # ---- WiX includes
    ns = 'xmlns="http://wixtoolset.org/schemas/v4/wxs"'
    hdr = '<?xml version="1.0" encoding="utf-8"?>\n<!-- GENERATED by scripts/windows-manifest.py from manifest.json. Do not edit. -->\n'
    dep = closure_dependents(libs)
    with open(os.path.join(gen, "manifest-defines.wxi"), "w", encoding="utf-8", newline="\n") as f:
        f.write(hdr + "<Include %s>\n" % ns)
        for k, v in (("InstallerVersion", iv), ("BundleVersion", inputs["bundle_version"]), ("ClientVersion", cv),
                     ("ManifestBaseUrl", base)):
            f.write('  <?define %s="%s"?>\n' % (k, xml_attr(v)))
        f.write("</Include>\n")
    with open(os.path.join(gen, "manifest-vars.wxi"), "w", encoding="utf-8", newline="\n") as f:
        f.write(hdr + '<Include %s xmlns:bal="http://wixtoolset.org/schemas/v4/wxs/bal">\n' % ns)
        f.write("  <!-- one switch per optional library; set on the Options page or on the command line (OPT_waypoint_chat=1): bal:Overridable is what lets the command line set them -->\n")
        for l in libs:
            if not l["required"]:
                f.write('  <Variable Name="OPT_%s" Type="numeric" Value="%d" bal:Overridable="yes" />\n' % (ident(l["id"]), 1 if l["default_on"] else 0))
        f.write("</Include>\n")
    with open(os.path.join(gen, "manifest-chain.wxi"), "w", encoding="utf-8", newline="\n") as f:
        f.write(hdr + "<Include %s>\n" % ns)
        f.write('  <!-- prerequisite: only if the runtime is missing (WebView2Present is searched in Bundle.wxs) -->\n')
        cz = "yes" if embed else "no"
        du = lambda u: "" if embed else ' DownloadUrl="%s"' % xml_attr(u)
        # the stub is always embedded (Compressed="yes", no DownloadUrl): a hash of Microsoft's moving download could not stay valid
        f.write('  <ExePackage Id="WebView2Runtime" SourceFile="%s" Compressed="yes" Cache="remove"\n'
                '              Permanent="yes" Vital="yes" DetectCondition="WebView2Present" InstallArguments="/silent /install" />\n'
                % xml_attr(wv))
        # Burn computes each payload's SHA-512 from SourceFile at build time (a Hash attribute cannot be given with it);
        # the file is the one the manifest hashed, and `check` re-verifies that after the build.
        c = comps[0]
        f.write('  <MsiPackage Id="Client" SourceFile="%s"%s Compressed="%s" Vital="yes" Visible="no">\n'
                '    <MsiProperty Name="INSTALLFOLDER" Value="[InstallFolder]" />\n  </MsiPackage>\n'
                % (xml_attr(cpath), du(c["url"]), cz))
        for l, c in zip(libs, comps[1:-1]):
            cond = ""
            if not l["required"]:
                cond = ' InstallCondition="%s"' % " OR ".join("OPT_" + ident(i) for i in sorted(dep[l["id"]])
                                                                 if not next(x for x in libs if x["id"] == i)["required"])
            f.write('  <MsiPackage Id="Lib_%s" SourceFile="%s"%s Compressed="%s" Vital="yes" Visible="no"%s />\n'
                    % (ident(l["id"]), xml_attr(os.path.join(msi, c["file"])), du(c["url"]), cz, cond))
        f.write("</Include>\n")
    print("wrote", os.path.join(out, "manifest.json"), "and the WiX includes in", gen)


def fetch_bytes(url):
    req = urllib.request.Request(url, headers={"User-Agent": "waypointmu-installer-check"})
    h256, h512, n = hashlib.sha256(), hashlib.sha512(), 0
    with urllib.request.urlopen(req, timeout=120) as r:
        for chunk in iter(lambda: r.read(1 << 20), b""):
            h256.update(chunk)
            h512.update(chunk)
            n += len(chunk)
    return h256.hexdigest(), h512.hexdigest(), n


def cmd_check_online(a):
    """download every component the manifest names from its url (http, https or file) and compare size and hashes: proves
    that the bundle's download sources exist and serve exactly the files it was built with"""
    m = json.load(open(a.manifest))
    bad = 0
    for c in m["components"]:
        if c.get("embedded") or "url" not in c:
            continue
        try:
            got = fetch_bytes(c["url"])
        except Exception as e:  # noqa: BLE001 - any failure is a failed source
            print("UNREACHABLE %s: %s (%s)" % (c["id"], c["url"], e))
            bad += 1
            continue
        if got != (c["sha256"], c["sha512"], c["size"]):
            print("MISMATCH %s: %s serves different bytes" % (c["id"], c["url"]))
            bad += 1
        else:
            print("ok %s" % c["url"])
    if bad:
        die("%d download source(s) are missing or wrong" % bad)
    print("online sources ok: %s" % m["base_url"])


def cmd_check(a):
    if a.online:
        return cmd_check_online(a)
    m = json.load(open(a.manifest))
    d = os.path.abspath(a.dir)
    bad = 0
    for c in m["components"]:
        p = os.path.join(d, c["file"])
        if not os.path.isfile(p):
            continue
        s256, s512, size = hashes(p)
        if (s256, s512, size) != (c["sha256"], c["sha512"], c["size"]):
            print("MISMATCH", c["id"])
            bad += 1
    if bad:
        die("%d component(s) differ from the manifest" % bad)
    ids = {c["id"] for c in m["components"]}
    for c in m["components"]:
        for r in c["requires"]:
            if r not in ids:
                die("%s requires unknown %s" % (c["id"], r))
    print("manifest ok: %d components" % len(m["components"]))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = p.add_subparsers(dest="cmd", required=True)
    f = sp.add_parser("fetch")
    f.add_argument("--work", required=True)
    f.add_argument("--packages", default=os.path.join(ROOT, "..", "waypointmu-packages"))
    f.add_argument("--gmcpkg", help="a built gmcpkg binary (else built from --gmcpkg-src at GMCPKG_REF)")
    f.add_argument("--gmcpkg-src", default=os.path.join(ROOT, "..", "gmcpkg"))
    f.set_defaults(fn=cmd_fetch)
    t = sp.add_parser("theme")
    t.add_argument("--work", required=True)
    t.set_defaults(fn=cmd_theme)
    m = sp.add_parser("manifest")
    m.add_argument("--work", required=True)
    m.add_argument("--out", required=True)
    m.add_argument("--base-url", required=True, help="where the MSIs will be published (the release download URL)")
    m.add_argument("--webview2-file", help="use this file as the WebView2 bootstrapper instead of downloading it")
    m.add_argument("--embed", action="store_true", help="offline variant: write gen-offline with every package embedded")
    m.add_argument("--variant", help="QA online variant: write gen-<name> with download URLs under --base-url (scratch manifest)")
    m.set_defaults(fn=cmd_manifest)
    c = sp.add_parser("check")
    c.add_argument("--manifest", required=True)
    c.add_argument("--dir", default=".")
    c.add_argument("--online", action="store_true", help="fetch every url in the manifest and compare it (needs the files published)")
    c.set_defaults(fn=cmd_check)
    a = p.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
