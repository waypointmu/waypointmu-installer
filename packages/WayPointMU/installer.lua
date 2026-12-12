-- WayPointMU installer: the terminal client (wpmu), the desktop client, and the
-- libraries they use. Everything product-specific lives here; lsinst knows none of it.

local VERSION = "0.3.1-beta.3"
local WPMU_VERSION = "0.3.0-beta.3"
local REPO    = "https://raw.githubusercontent.com/waypointmu/waypointmu-packages/main"
local ROOT    = "trust/gmcp-root-1.json"   -- the root the clients trust (public)

installer.meta{
  id = "org.waypointmu",
  short = "wpmu",
  name = "WayPointMU",
  version = VERSION,
  license = "GPL-3.0-or-later",
  homepage = "https://github.com/waypointmu",
  summary = "WayPointMU is a modern MU* client for the terminal and the desktop.",
  capabilities = { "filesystem", "process", "network" },
  -- bundled by default; `--source auto` also looks for newer releases
  source = "bundled",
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
  id = "update_libs", type = "bool", default = true,
  label = "Download the newest libraries",
  description = "Fetch the latest signed libraries from the WayPointMU repository. Without a connection the copies in this installer are used.",
}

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
    asset = "waypointmu-client-{version}-linux-{arch}.tar.gz", checksums = "SHA256SUMS",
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
    channels = { stable = "v*-rel", beta = "v*-beta*", alpha = "v*-alpha*" },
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
-- checks their signatures and installs them: into ~/.wpmu/pkgs for you, or into
-- /usr/local/share/waypointmu/pkgs for everyone, where every user reads them in place.

installer.group{ id = "libs", title = "Install WayPointMU Libraries" }

local LIBS = {
  { name = "tf-lib", title = "Standard TF Library", seed = "tf-lib-5.0.8.mudcpk", version = "5.0.8",
    required = true, desc = "The TinyFugue standard library both clients are built on." },
  { name = "cairn-tf", title = "Cairn TF Library", seed = "cairn-tf-0.1.4.mudcpk", version = "0.1.4",
    required = true, desc = "WayPointMU's own TF library: the boot layer and panel keys of both clients." },
  { name = "help", title = "Help Library", seed = "help-0.2.3.mudcpk", version = "0.2.3",
    default = true, desc = "The help topics shown by wpmu and the desktop client." },
  { name = "object-editor-client", id = "lib-object-editor", title = "Object Editor",
    seed = "object-editor-client-1.1.5.mudcpk", version = "1.1.5", default = true, gui = true,
    platform = "waypointmu-client", depends = { "gui" }, client_package = true,
    desc = "Edit MUSH objects, attributes and code in a window of the desktop client." },
}

local STAGED = {}   -- absolute paths of the library files to install, in order
local FOR_CLIENT = {}   -- packages for the desktop client only (its object editor): {lib, absolute path}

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
  if lib.client_package then
    -- not a library wpmu works with: it is for the desktop client's own package manager, so wpmu's --install-libs
    -- would turn it away. It is installed after the components, from the copy this installer carries.
    FOR_CLIENT[#FOR_CLIENT + 1] = { lib = lib, file = ctx:path("payload/libs/" .. lib.seed) }
    ctx:log("info", lib.title .. " " .. lib.version .. " (from this installer, for the desktop client)")
    return
  end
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

-- After every component: wpmu installs the staged libraries. If wpmu is not at hand (only the desktop
-- client was chosen and the installer carries no wpmu), the files are put where both clients look for
-- the libraries that came with them, and they install them at their first start.
installer.on("post_install", function(ctx)
  local wpmu = ctx.selected.tui and (ctx.paths.bin .. "/wpmu") or ctx:path("payload/wpmu/bin/wpmu")
  if #STAGED > 0 then
    local argv = { wpmu, "--install-libs" }
    if ctx.scope == "global" then argv[#argv + 1] = "--system" end
    for _, f in ipairs(STAGED) do argv[#argv + 1] = f end
    local ok, err = pcall(function()
      local r = ctx:run{ argv = argv, timeout = "120s" }
      ctx:log("info", (r.stdout:gsub("%s+$", "")))
    end)
    if not ok then
      ctx:log("warn", "wpmu could not install the libraries (" .. tostring(err) .. "); they will be installed when a client first starts")
      local dest = ctx.scope == "user" and "$userhome/.wpmu/libs" or "$root/usr/local/share/waypointmu/libs"
      for _, f in ipairs(STAGED) do
        ctx:install_file{ from = f, to = dest .. "/" .. f:match("([^/]+)$"), mode = "0644" }
      end
    end
  end

  -- Packages for the desktop client: into the data folder both programs share (wpmu --paths names it), as the
  -- client's platform, with the package tool this installer carries. The signature is checked against the root.
  if #FOR_CLIENT == 0 then return end
  if ctx.scope ~= "user" then
    ctx:log("info", "The object editor is installed per person: in the desktop client, open Package Manager and install waypointmu/object-editor-client.")
    return
  end
  local ok, err = pcall(function()
    local r = ctx:run{ argv = { wpmu, "--paths" }, timeout = "20s" }
    local home = r.stdout:match("data folder%s+(%S+)")
    if not home then error("wpmu did not say where its data folder is") end
    local g = ctx:tool("gmcpkg")
    for _, item in ipairs(FOR_CLIENT) do
      g:run(spec(gmcpkg_args(ctx, home .. "/gmcpkg", item.lib), { "install", item.file }, { timeout = "120s" }))
      ctx:log("info", item.lib.title .. " " .. item.lib.version .. " installed for the desktop client")
    end
  end)
  if not ok then
    ctx:log("warn", "The object editor could not be installed (" .. tostring(err) .. "); install waypointmu/object-editor-client from the Package Manager in the desktop client.")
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
