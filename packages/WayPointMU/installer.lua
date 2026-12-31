-- WayPointMU installer: the terminal client (wpmu), the desktop client, and the
-- libraries they use. Everything product-specific lives here; lsinst knows none of it.

local INSTALLER_VERSION = "0.4.6-beta.6"  -- this installer's own (see versions.env)
local VERSION = "0.4.6-beta.6"           -- the desktop client's
local WPMU_VERSION = "0.4.6-beta.6"
local REPO    = "https://raw.githubusercontent.com/waypointmu/packages/main"
local ROOT    = "trust/gmcp-root-1.json"   -- the root the clients trust (public)

installer.meta{
  id = "org.waypointmu",
  short = "wpmu",
  name = "WayPointMU",
  version = INSTALLER_VERSION,
  license = "GPL-3.0-or-later",
  homepage = "https://github.com/waypointmu",
  summary = "WayPointMU is a modern MU* client for the terminal and the desktop.",
  capabilities = { "filesystem", "process", "network" },
  -- the copies in this installer, unless a newer release exists online and the person says to take it (a terminal
  -- run asks; the graphical one has the "Which versions" option; --opt source=auto takes the newer without asking)
  source = "ask",
  -- the releases are betas for now: the newest beta or stable counts as "newer"
  channel = "beta",
}

-- Where things go (docs: LAYOUT.md).
--   user:   programs in ~/.local/bin, wpmu's own scripts in ~/.local/lib/wpmu, the data folder
--           (settings, libraries, worlds) in ~/.wpmu, which is also the install location the wizard shows
--   global: /usr/local/bin, /usr/local/lib/wpmu, the signed libraries in /usr/local/share/waypointmu/pkgs
--           (every user reads them in place), and a commented /etc/wpmu/common.rc for the administrator
-- Both programs search several places and take the first that has what they need (wpmu --paths shows
-- them), so a program put somewhere else by the person who installs it is still found.
installer.layout{
  kind = "xdg",
  prefix = "$HOME/.wpmu",
  bin = "$HOME/.local/bin",
  lib = "$HOME/.local/lib/wpmu",
  data = "$prefix",
  config = "$prefix",
  state = "$prefix",
}

local SYSTEM_RC = [[
;;; The administrator's startup file for WaypointMU, read by both clients (wpmu and the WaypointMU
;;; Client) before anyone's own startup files, so everything a person sets in ~/.wpmurc comes after it.
;;; /etc/wpmu/tui.rc and /etc/wpmu/gui.rc, if you make them, run after this one for wpmu and for the
;;; desktop client alone. The file must belong to root and not be writable by others, or it is skipped.
;;;
;;; A restriction set here cannot be lifted later by a person's own file: /restrict only goes up.
;;;
;;; /restrict shell
;;; /set squatter_bind=127.0.0.1
]]

installer.ui{
  title = "WayPointMU Setup",
  subtitle = "A modern MU* client for the terminal and the desktop.",
  icon = "brand/icon-128.png",
  logo = "brand/icon-128.png",
  accent = "#2DD4D4",
  background = "#0B1220",
  welcome = "WayPointMU connects you to MU*, MUSH and MUD worlds, with a full-screen terminal client and a desktop client that share the same libraries.",
  finished = "WayPointMU is installed. Start it from your application menu, or run wpmu in a terminal.",
}

installer.finish{
  launch = { label = "Start WayPointMU now", argv = { "$bin/waypointmu-client" }, component = "gui", default = true },
}

installer.tool{ id = "gmcpkg", path = "payload/tools/gmcpkg-{arch}" }

installer.option{
  id = "desktop_shortcut", type = "bool", default = true,
  label = "Create a desktop shortcut",
  description = "Adds an icon to your Desktop folder for the desktop client.",
  when = function(ctx) return ctx.gui end,
}
installer.option{
  id = "source", type = "choice", default = "ask",
  label = "Which versions of the clients to install",
  description = "The clients in this installer always work offline. When a newer release exists on GitHub, \"ask\" tells you and asks in a terminal (the graphical installer then keeps its own copy); \"Newer release\" takes it; \"The versions in this installer\" never looks.",
  choices = {
    { value = "ask", label = "Ask me when a newer release exists" },
    { value = "auto", label = "Newer release from GitHub if there is one" },
    { value = "bundled", label = "The versions in this installer" },
  },
}
installer.option{
  id = "stop_running", type = "bool", default = false,
  label = "Close WayPointMU if it is running",
  description = "Installing over a running WayPointMU would change its programs and libraries under it. Leave this off to be asked to quit it yourself; switch it on to let the installer ask it to close (it is never forced).",
}
installer.option{
  id = "update_libs", type = "bool", default = true,
  label = "Download the newest libraries",
  description = "Fetch the latest signed libraries from the WayPointMU repository. Without a connection the copies in this installer are used.",
}

-- A running WayPointMU ---------------------------------------------------------
-- Installing over a running client or wpmu would replace its programs, scripts and libraries under it. The files
-- are swapped by rename (so nothing breaks), but the program keeps the old ones in memory and the libraries it has
-- loaded change. So setup looks for programs of this install that are running, and either asks the person to quit
-- them, or (the option) asks them to close with SIGTERM, which both clients treat as a normal exit, and waits.
-- It never kills. Only this install's own programs are looked for (what /proc/<pid>/exe points to).
local FIND_RUNNING = [[
proc=${WPMU_SETUP_PROC:-/proc}
me=$(id -u)
for p in "$proc"/[0-9]*; do
  e=$(readlink "$p/exe" 2>/dev/null) || continue
  e=${e% (deleted)}
  for want in "$@"; do
    if [ "$e" = "$want" ]; then
      pid=${p##*/}
      owner=$(stat -c %u "$p" 2>/dev/null || stat -f %u "$p" 2>/dev/null || echo "$me")
      echo "$pid $owner $e"
    fi
  done
done
exit 0
]]

local function running_programs(ctx)
  local r = ctx:run{ argv = { "sh", "-c", FIND_RUNNING, "find", ctx.paths.bin .. "/wpmu", ctx.paths.bin .. "/waypointmu-client" },
    allow_failure = true, timeout = "15s" }
  local out = {}
  for pid, owner, exe in r.stdout:gmatch("(%d+) (%d+) ([^\n]+)") do
    out[#out + 1] = { pid = pid, owner = owner, exe = exe }
  end
  return out
end

installer.on("pre_install", function(ctx)
  local found = running_programs(ctx)
  if #found == 0 then return end
  local names = {}
  for _, f in ipairs(found) do names[#names + 1] = f.exe:match("([^/]+)$") .. " (process " .. f.pid .. ")" end
  local list = table.concat(names, ", ")
  if not ctx.options.stop_running then
    error("WayPointMU is running: " .. list .. ". Quit it (every window and every wpmu), then run this setup again; " ..
      "or run it with the option \"Close WayPointMU if it is running\" (--opt stop_running=true).", 0)
  end
  local me = ctx:run{ argv = { "id", "-u" }, allow_failure = true }.stdout:gsub("%s+", "")
  local pids = {}
  for _, f in ipairs(found) do
    if f.owner ~= me then
      error("WayPointMU is running for another user: " .. list .. ". Ask them to quit it, then run this setup again.", 0)
    end
    pids[#pids + 1] = f.pid
  end
  ctx:log("info", "Asking WayPointMU to close: " .. list)
  local argv = { "kill", "-TERM" }
  for _, pid in ipairs(pids) do argv[#argv + 1] = pid end
  ctx:run{ argv = argv, allow_failure = true }
  for _ = 1, 20 do
    ctx:run{ argv = { "sleep", "0.5" }, allow_failure = true }
    if #running_programs(ctx) == 0 then return end
  end
  error("WayPointMU did not close within ten seconds (" .. list .. "). Quit it yourself, then run this setup again.", 0)
end)

-- Clients -------------------------------------------------------------------

-- The libraries, as the two clients declare them: no names or versions are written in this repository.
-- scripts/build.sh fills this in (scripts/resolve-libs.py) from the clients at the tags being packaged.
local SEEDS = {} -- filled by scripts/resolve-libs.py

-- the desktop client's Object Editor keeps the component id earlier installs recorded
local COMPONENT_IDS = { ["object-editor-client"] = "lib-object-editor" }
local function lib_id(name) return COMPONENT_IDS[name] or ("lib-" .. name) end

-- what both clients need at start
local CORE_LIBS = {}
for _, seed in ipairs(SEEDS) do
  if seed.required then CORE_LIBS[#CORE_LIBS + 1] = lib_id(seed.name) end
end

installer.component{
  id = "gui",
  title = "Install WayPointMU Client (GUI)",
  description = "The desktop client: windows, panels, the object editor and a menu entry.",
  default = true, gui = true,
  depends = CORE_LIBS,
  size = 52 * 1024 * 1024,
  source = {
    provider = "github", repo = "waypointmu/waypointmu-client",
    channels = { stable = "v*-rel", beta = "v*-beta*", alpha = "v*-alpha*" },
    asset = "WaypointMU-{version}-linux-{arch}.tar.gz", checksums = "SHA256SUMS",
  },
  bundled = { path = "payload/client", version = VERSION },
  install = {
    binary = { from = "WaypointMU", to = "$bin/waypointmu-client" },
    desktop = { file = "WaypointMU.desktop", icon = "WaypointMU.png" },
    icon = { sizes = { "16", "24", "32", "48", "64", "128", "256", "512" } },
    path = { dirs = { "bin" }, target = "both" },
  },
  requires = {
    packages = {
      debian = { "libgtk-3-0", "libwebkit2gtk-4.1-0" }, ubuntu = { "libgtk-3-0", "libwebkit2gtk-4.1-0" },
      fedora = { "gtk3", "webkit2gtk4.1" }, arch = { "gtk3", "webkit2gtk-4.1" },
    },
  },
  hooks = {
    post_install = function(ctx)
      if ctx.options.desktop_shortcut and ctx.scope == "user" then
        ctx:shortcut{
          name = "WayPointMU", comment = "A modern MU* client", exec = "$bin/waypointmu-client",
          icon = "WaypointMU", categories = "Network;Game;", where = "desktop",
        }
      end
    end,
  },
}

installer.component{
  id = "tui",
  title = "Install WayPointMU Client (terminal)",
  description = "wpmu: the full-screen terminal client, TinyFugue compatible.",
  default = true,
  depends = CORE_LIBS,
  size = 18 * 1024 * 1024,
  source = {
    provider = "github", repo = "waypointmu/wpmu",
    channels = { stable = "v*-r.*", beta = "v*-beta*", alpha = "v*-alpha*" },
    asset = "wpmu-{version}-linux-{arch}.tar.gz", checksums = "SHA256SUMS",
  },
  bundled = { path = "payload/wpmu", version = WPMU_VERSION },
  install = {
    binary = { from = "bin/wpmu", to = "$bin/wpmu" },
    files = { { from = "lib/wpmu", to = "$lib" } },
    path = { dirs = { "bin" }, target = "both" },
  },
  hooks = {
    post_install = function(ctx)
      -- wpmu uses its scripts folder only when it says which version it is, whoever installed it;
      -- install.json is what its own /update reads
      ctx:write_file{ to = "$lib/VERSION", content = WPMU_VERSION .. "\n" }
      ctx:write_file{
        to = "$lib/install.json",
        content = '{\n  "scope": "' .. ctx.scope .. '",\n  "bindir": "' .. ctx.paths.bin .. '",\n  "libdir": "' .. ctx.paths.lib ..
          '",\n  "version": "' .. WPMU_VERSION .. '"\n}\n',
      }
      if ctx.scope == "global" then
        ctx:write_file{ to = "$root/etc/wpmu/common.rc", content = SYSTEM_RC, config = true }
      end
    end,
  },
}

-- Libraries -----------------------------------------------------------------
-- A library is a signed .mudcpk. The copy in this installer always works; with a connection,
-- gmcpkg (bundled) fetches the newest signed release instead. Each component only stages the file;
-- once everything is in place the product's post_install hands the staged files to wpmu, which
-- checks their signatures and installs them, recording in packages.json what each is for: into ~/.wpmu for you,
-- or into /usr/local/share/waypointmu for everyone, where every account reads them in place.

installer.group{ id = "libs", title = "Install WayPointMU Libraries" }

local LIBS = {}
for _, seed in ipairs(SEEDS) do
  local lib = { name = seed.name, id = lib_id(seed.name), title = seed.title, desc = seed.desc, version = seed.version,
    seed = seed.seed, required = seed.required, default = true }
  if not seed.tui then
    lib.gui, lib.depends = true, { "gui" }
    for _, name in ipairs(seed.requires) do lib.depends[#lib.depends + 1] = lib_id(name) end
  end
  LIBS[#LIBS + 1] = lib
end

local STAGED = {}   -- absolute paths of the library files to install, in order, each once
local function add_staged(path)
  for _, p in ipairs(STAGED) do if p == path then return end end
  STAGED[#STAGED + 1] = path
end

-- built into the clients, never installed from the repository
local BUILT_IN = { ["c/waypointmu/cairn-js"] = true, ["c/waypointmu/cairn-lua"] = true }

-- gmcpkg is told the same host rules the clients use, so what it offers is what they accept. Both clients take what
-- targets the desktop client, at their release (a pre-release tag counts as that release, as in the clients).
local function gmcpkg_args(ctx, data, version)
  return {
    "-data", data, "-root", ctx:path(ROOT), "-platform", "waypointmu-client",
    "-platform-version", version:match("^%d+%.%d+%.%d+"),
    "-lang", "lua,js,tf", "-contained", "lua,js", "-yes", "-run",
  }
end

-- a command spec: the gmcpkg arguments, then the shared ones, with options
local function spec(base, args, opts)
  local out = {}
  for _, v in ipairs(args) do out[#out + 1] = v end
  for _, v in ipairs(base) do out[#out + 1] = v end
  for k, v in pairs(opts or {}) do out[k] = v end
  return out
end

local function data_dir(ctx) return ctx.paths.cache .. "/installer-gmcpkg" end

-- Newest release of a library: downloaded and verified by gmcpkg, then staged. gmcpkg resolves what the library needs
-- (requires, provides, conflicts, the host's abi, platform and languages) and lists every package it brought; all of
-- them are staged, the dependencies before the library, except what the clients have built in (BUILT_IN).
-- An abi_mismatch here (the gmcpkg in this installer predates the host-abi profile: see README, "Latest and the
-- offline copies") makes the caller use the copy in this installer.
local function fetch_library(ctx, lib)
  local g, data = ctx:tool("gmcpkg"), data_dir(ctx)
  local base = gmcpkg_args(ctx, data, lib.gui and VERSION or WPMU_VERSION)
  g:run(spec(base, { "source", "add", "main", REPO, "-trust", "-json" }, { allow_failure = true, timeout = "60s" }))
  local res = g:json(spec(base, { "install", "c/waypointmu/" .. lib.name, "-no-activate", "-json" }, { timeout = "180s" }))
  local items = res.result
  if not items or not items[1] then error("the repository returned nothing for " .. lib.name) end
  local want, version, ordered = "c/waypointmu/" .. lib.name, nil, {}
  for _, item in ipairs(items) do
    if item.id == want then version = item.version end
  end
  for _, item in ipairs(items) do
    if item.id ~= want then ordered[#ordered + 1] = item end
  end
  for _, item in ipairs(items) do
    if item.id == want then ordered[#ordered + 1] = item end
  end
  local staged = {}
  for _, item in ipairs(ordered) do
    if not BUILT_IN[item.id] then
      local path = data .. "/" .. item.dir .. "/package"
      staged[#staged + 1] = path
      if item.id ~= want then
        ctx:log("info", "  " .. item.id .. " " .. item.version .. " is needed by " .. lib.title .. " (installed with it)")
      end
    end
  end
  for _, path in ipairs(staged) do add_staged(path) end
  return version or items[1].version
end

local function seed_library(ctx, lib)
  add_staged(ctx:path("payload/libs/" .. lib.seed))
  return lib.version
end

local function install_library(ctx, lib)
  if ctx.options.update_libs and not ctx.offline then
    local ok, result = pcall(fetch_library, ctx, lib)
    if ok then
      ctx:log("info", lib.title .. " " .. result .. " (latest, downloaded)")
      return
    end
    ctx:log("warn", lib.title .. ": using the copy in this installer (" .. tostring(result) .. ")")
  end
  ctx:log("info", lib.title .. " " .. seed_library(ctx, lib) .. " (from this installer)")
end

-- After every component: wpmu installs the staged files, all of them, whatever each is for. The index it writes
-- (packages.json beside pkgs/, in ~/.wpmu for you or /usr/local/share/waypointmu for everyone) records which
-- program a package is for, and each program uses only the packages that name it: the object editor is the
-- desktop client's, the libraries are both clients'. If wpmu is not at hand (only the desktop client was chosen
-- and the installer carries no wpmu), the files are put where both clients look for the libraries that came with
-- them, and they install them at their first start.
installer.on("post_install", function(ctx)
  if #STAGED == 0 then return end
  local wpmu = ctx.selected.tui and (ctx.paths.bin .. "/wpmu") or ctx:path("payload/wpmu/bin/wpmu")
  local argv = { wpmu, "--install-libs" }
  if ctx.scope == "global" then argv[#argv + 1] = "--system" end
  for _, f in ipairs(STAGED) do argv[#argv + 1] = f end
  local ok, err = pcall(function()
    local r = ctx:run{ argv = argv, timeout = "120s" }
    ctx:log("info", (r.stdout:gsub("%s+$", "")))
  end)
  if ok then
    -- uninstalling takes out what wpmu put in the packages folder, before the program that knows how goes
    -- (with no wpmu installed there is none to ask, and the packages stay)
    if ctx.selected.tui then
      local undo = { wpmu, "--uninstall-libs" }
      if ctx.scope == "global" then undo[#undo + 1] = "--system" end
      for _, lib in ipairs(LIBS) do undo[#undo + 1] = lib.name end
      -- and whatever else the index already names (a library an earlier, online install added, which this run did
      -- not offer), so uninstalling leaves none behind
      local index = ctx.scope == "global" and "/usr/local/share/waypointmu/packages.json" or (ctx.paths.data .. "/packages.json")
      local r = ctx:run{ argv = { "sh", "-c", 'grep -o \'"c/waypointmu/[A-Za-z0-9._-]*"\' "$1" 2>/dev/null | tr -d \'"\' | sed "s|^c/waypointmu/||" | sort -u; exit 0', "x", index },
        allow_failure = true }
      for name in r.stdout:gmatch("[^\n]+") do undo[#undo + 1] = name end
      -- and whatever else the index already names (a library an earlier, online install added, which this run did
      -- not offer), so uninstalling leaves none behind
      local index = ctx.scope == "global" and "/usr/local/share/waypointmu/packages.json" or (ctx.paths.data .. "/packages.json")
      local r = ctx:run{ argv = { "sh", "-c", 'grep -o \'"c/waypointmu/[A-Za-z0-9._-]*"\' "$1" 2>/dev/null | tr -d \'"\' | sed "s|^c/waypointmu/||" | sort -u; exit 0', "x", index },
        allow_failure = true }
      for name in r.stdout:gmatch("[^\n]+") do undo[#undo + 1] = name end
      ctx:at_uninstall{ argv = undo, timeout = "60s" }
    end
    return
  end
  ctx:log("warn", "wpmu could not install the libraries (" .. tostring(err) .. "); they will be installed when a client first starts")
  local dest = ctx.scope == "user" and "$userhome/.wpmu/libs" or "$root/usr/local/share/waypointmu/libs"
  for _, f in ipairs(STAGED) do
    ctx:install_file{ from = f, to = dest .. "/" .. f:match("([^/]+)$"), mode = "0644" }
  end
end)

-- What the repository has now, so the wizard can show a newer release of a carried library. It offers nothing the
-- clients do not declare.
local function newest_versions(ctx)
  if ctx.offline or not ctx.options.update_libs then return {} end
  local ok, res = pcall(function()
    local g = ctx:tool("gmcpkg")
    -- (ctx.paths does not exist yet while the components are being listed: a folder of its own for the lookup)
    local data = ctx:run{ argv = { "sh", "-c", 'echo "${XDG_CACHE_HOME:-$HOME/.cache}/wpmu-setup-lookup"' } }.stdout:gsub("%s+$", "")
    local base = gmcpkg_args(ctx, data, VERSION)
    g:run(spec(base, { "source", "add", "main", REPO, "-trust", "-json" }, { allow_failure = true, timeout = "10s" }))
    return g:json(spec(base, { "search", "-json" }, { timeout = "10s" }))
  end)
  local out = {}
  if ok and res.result then
    for _, item in ipairs(res.result.items or {}) do out[item.id] = item.latest end
  end
  return out
end

local function component_for(lib)
  return {
    id = lib.id or ("lib-" .. lib.name), title = lib.title, description = lib.desc,
    parent = "libs", required = lib.required, default = lib.default, gui = lib.gui,
    depends = lib.depends, size = 400 * 1024,
    source = { provider = "none", version = lib.version },
    hooks = { install = function(c) install_library(c, lib) end },
  }
end

installer.components_from(function(ctx)
  local out, latest = {}, newest_versions(ctx)
  for _, lib in ipairs(LIBS) do
    local comp = component_for(lib)
    -- with a connection the wizard shows the newest version the repository has; the copy here is the fallback
    local newest = latest["c/waypointmu/" .. lib.name]
    if newest and newest ~= lib.version then
      comp.source = { provider = "none", version = newest }
      comp.description = lib.desc .. " (newest " .. newest .. "; this installer carries " .. lib.version .. ")"
    end
    out[#out + 1] = comp
  end
  return out
end)
