-- WayPointMU installer: the terminal client (wpmu), the desktop client, and the
-- libraries they use. Everything product-specific lives here; lsinst knows none of it.

local INSTALLER_VERSION = "0.4.5-beta.3"  -- this installer's own (see versions.env)
local VERSION = "0.4.5-beta.3"           -- the desktop client's
local WPMU_VERSION = "0.4.5-beta.3"
local REPO    = "https://raw.githubusercontent.com/waypointmu/waypointmu-packages/main"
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

local CORE_LIBS = { "lib-tf-lib", "lib-cairn-tf", "lib-help" }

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

-- The desktop client's own widget libraries: they need the desktop client, and each needs layout-core and the art kit.
local WIDGET = { platform = "waypointmu-client", gui = true, default = true }
local function widget(t)
  t.platform, t.gui, t.default = WIDGET.platform, WIDGET.gui, WIDGET.default
  t.depends = t.depends or { "gui", "lib-layout-core", "lib-waypoint-art-kit" }
  return t
end

-- name-version.mudcpk must be in SEED_LIBS of versions.env (scripts/build.sh checks it, and that the client's own
-- libs/ has nothing newer)
local LIBS = {
  { name = "tf-lib", title = "Standard TF Library", seed = "tf-lib-5.0.8.mudcpk", version = "5.0.8",
    required = true, desc = "The TinyFugue standard library both clients are built on." },
  { name = "cairn-tf", title = "Cairn TF Library", seed = "cairn-tf-0.1.4.mudcpk", version = "0.1.4",
    required = true, desc = "WayPointMU's own TF library: the boot layer and panel keys of both clients." },
  { name = "help", title = "Help Library", seed = "help-0.3.1.mudcpk", version = "0.3.1",
    default = true, desc = "The help topics shown by wpmu and the desktop client." },
  { name = "object-editor-client", id = "lib-object-editor", title = "Object Editor",
    seed = "object-editor-client-1.2.1.mudcpk", version = "1.2.1", default = true, gui = true,
    platform = "waypointmu-client", depends = { "gui" },
    desc = "Edit MUSH objects, attributes and code in a window of the desktop client." },
  widget{ name = "layout-core", title = "Layout Core", seed = "layout-core-0.1.4.mudcpk", version = "0.1.4",
    depends = { "gui" }, desc = "The panel and layout machinery the desktop client's widgets are built on." },
  widget{ name = "waypoint-art-kit", title = "Waypoint Art Kit", seed = "waypoint-art-kit-0.1.0.mudcpk", version = "0.1.0",
    depends = { "gui" }, desc = "Shared artwork for the desktop client's widgets." },
  widget{ name = "waypoint-chat", title = "Waypoint Chat", seed = "waypoint-chat-0.2.12.mudcpk", version = "0.2.12",
    desc = "The chat window: channels, tells and history." },
  widget{ name = "waypoint-quickbar", title = "Waypoint Quickbar", seed = "waypoint-quickbar-0.1.5.mudcpk", version = "0.1.5",
    desc = "A bar of buttons for the commands you use most." },
  widget{ name = "waypoint-vitals", title = "Waypoint Vitals", seed = "waypoint-vitals-0.1.2.mudcpk", version = "0.1.2",
    desc = "Health and status bars." },
  widget{ name = "waypoint-mapper", title = "Waypoint Mapper", seed = "waypoint-mapper-0.2.2.mudcpk", version = "0.2.2",
    desc = "The automapper." },
  widget{ name = "waypoint-favlayouts", title = "Waypoint Layouts", seed = "waypoint-favlayouts-0.4.2.mudcpk", version = "0.4.2",
    depends = { "gui" }, desc = "Favourite window layouts, per world." },
  widget{ name = "waypoint-contrib", title = "Waypoint Contributed Widgets", seed = "waypoint-contrib-0.1.1.mudcpk", version = "0.1.1",
    desc = "Widgets contributed by players." },
  widget{ name = "waypoint-room", title = "Waypoint Room", seed = "waypoint-room-0.1.7.mudcpk", version = "0.1.7",
    desc = "The room window: description, exits and who is here." },
}

local STAGED = {}   -- absolute paths of the library files to install, in order

-- gmcpkg is told the same host rules the clients use, so what it offers is what they accept.
local function gmcpkg_args(ctx, data, lib)
  return {
    "-data", data, "-root", ctx:path(ROOT), "-platform", lib and lib.platform or "waypointmu-engine",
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

-- Newest release of a library: downloaded and verified by gmcpkg, then staged.
local function fetch_library(ctx, lib)
  local g, data = ctx:tool("gmcpkg"), data_dir(ctx)
  local base = gmcpkg_args(ctx, data, lib)
  g:run(spec(base, { "source", "add", "main", REPO, "-trust", "-json" }, { allow_failure = true, timeout = "60s" }))
  local res = g:json(spec(base, { "install", "waypointmu/" .. lib.name, "-no-activate", "-json" }, { timeout = "180s" }))
  local item = res.result and res.result[1]
  if not item then error("the repository returned nothing for " .. lib.name) end
  STAGED[#STAGED + 1] = data .. "/" .. item.dir .. "/package"
  return item.version
end

local function seed_library(ctx, lib)
  STAGED[#STAGED + 1] = ctx:path("payload/libs/" .. lib.seed)
  return lib.version
end

local function install_library(ctx, lib)
  if ctx.options.update_libs and not ctx.offline then
    local ok, result = pcall(fetch_library, ctx, lib)
    if ok then
      ctx:log("info", lib.title .. " " .. result .. " (downloaded)")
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

-- built into the clients, never installed from the repository
local BUILT_IN = { ["waypointmu/cairn-js"] = true, ["waypointmu/cairn-lua"] = true }

-- Other libraries the repository offers, when it can be reached quickly.
local function discover(ctx, known)
  local extra = {}
  if ctx.offline or not ctx.options.update_libs then return extra end
  local ok, res = pcall(function()
    local g, data = ctx:tool("gmcpkg"), data_dir(ctx)
    local base = gmcpkg_args(ctx, data)
    g:run(spec(base, { "source", "add", "main", REPO, "-trust", "-json" }, { allow_failure = true, timeout = "10s" }))
    return g:json(spec(base, { "search", "-json" }, { timeout = "10s" }))
  end)
  if not ok or not res.result then return extra end
  for _, item in ipairs(res.result.items or {}) do
    if not known[item.id] and not BUILT_IN[item.id] then
      extra[#extra + 1] = {
        name = item.id:gsub("^waypointmu/", ""), title = item.title, desc = item.description,
        version = item.latest,
      }
    end
  end
  return extra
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
  local out, known = {}, {}
  for _, lib in ipairs(LIBS) do
    known["waypointmu/" .. lib.name] = true
    out[#out + 1] = component_for(lib)
  end
  for _, lib in ipairs(discover(ctx, known)) do
    out[#out + 1] = component_for(lib)
  end
  return out
end)
