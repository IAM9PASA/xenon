-- xenon cli. from a source checkout it runs through bin/xenon(.cmd), which sets XENON_CWD to the folder
-- you called it from. the release exe (tools/bundle.luau + lune build) runs in your folder directly.
--   xenon init [folder]                     new project from template/ (folder must be new or empty)
--   xenon plugin                            install the studio plugin
--   xenon status [--port N] [--json] [--wait [--timeout S]]   server + studio sync state (scripts: --json / --wait)
--   xenon sourcemap [project.json] [--output F] [--watch] [--include-non-scripts]   sourcemap.json for luau-lsp
--   xenon serve [project.json] [--port N]   sync that project to studio (default: ./default.project.json, port 34872)
--   xenon studio [place.rbxl] [--view]      open a place in rustudio without a window, synced, for an ai (mcp)
--   xenon update [--check]                  newest xenon from github (through rokit) + its studio plugin
--   xenon build                             build + install the studio plugin
--   xenon test                              run the tests
--   xenon version | help

-- SERVICES -------------------------

local fs = require("@lune/fs")
local process = require("@lune/process")
local net = require("@lune/net")
local task = require("@lune/task")
local serde = require("@lune/serde")

local assets = require("./src/assets")


-- VARIABLES -------------------------

local VERSION = "0.10.0"
local DEFAULT_PORT = 34872

local args = process.args
local command = args[1] or "help"
-- the launcher changes into the xenon folder (so lune is found), the user's folder comes in through XENON_CWD
local caller_dir = ((process.env.XENON_CWD or process.cwd):gsub("[/\\]+$", ""))

local HELP = [[
xenon - safe roblox script sync: disk -> studio live, studio -> disk on Pull.

usage:
  xenon init [folder] [--name "Name"]     new game project (default: this folder, must be empty)
  xenon serve [project.json] [--port N]   start syncing (run it in your game folder)
  xenon plugin                            install the studio plugin
  xenon status [--port N]                 is a xenon server running on that port, for which project
      --json                              machine-readable: server + plugin state (connected, auto, in_sync)
      --wait [--timeout S]                wait until studio has every file change (exit 1 on timeout, default 30)
  xenon sourcemap [project.json]          write sourcemap.json for luau-lsp (same mapping as serve)
      --output F  --watch  --include-non-scripts
  xenon studio [place.rbxl]               open a place in Rustudio without a window, synced, for an AI (MCP)
      --view                              draw it too, so screenshots work (needs far more memory)
      --plugin FILE                       load this plugin too (repeat for more)
      --plugins                           load every plugin Roblox Studio has on this computer
      --project F  --port N  --rustudio PATH
      --list | --stop <pid|all>           places opened this way (closing does not save)
  xenon update                            update xenon (rokit) and the studio plugin to the newest release
      --check                             only say if a newer version exists (exit 1 when one does)
  xenon version                           print the version

from a source checkout also:
  xenon build                             build Xenon.rbxm + install the plugin
  xenon test                              run the tests

then in studio: Plugins tab -> Xenon -> Connect]]


-- FUNCTIONS -------------------------

local function is_absolute(path: string): boolean
	return path:match("^%a:[/\\]") ~= nil or path:sub(1, 1) == "/" or path:sub(1, 1) == "\\"
end

local function fail(message: string)
	print("[xenon] " .. message)
	process.exit(1)
end

local function serve()
	local project_arg, port = nil, DEFAULT_PORT
	local i = 2
	while i <= #args do
		local value = args[i]
		if value == "--port" or value == "-p" then
			port = tonumber(args[i + 1]) or fail("--port needs a number")
			i += 2
		else
			project_arg = value
			i += 1
		end
	end

	local project_file = project_arg or "default.project.json"
	if not is_absolute(project_file) then
		project_file = caller_dir .. "/" .. project_file
	end
	if not fs.isFile(project_file) then
		fail(`no project file at {project_file}\nrun it in your game folder, or pass the path: xenon serve path/to/default.project.json`)
	end

	require("./src/server").start(project_file, port)
end

local function open_studio()
	local studio = require("./src/studio")
	local place, project_file, port, view, rustudio_path = nil, nil, nil, false, nil
	local plugins = {}
	local i = 2
	while i <= #args do
		local value = args[i]
		if value == "--list" then
			return studio.list()
		elseif value == "--stop" then
			local which = args[i + 1] or fail("--stop needs a pid (see xenon studio --list) or: all")
			if not studio.stop(which) then
				process.exit(1)
			end
			return
		elseif value == "--view" then
			view = true
			i += 1
		elseif value == "--plugins" then
			for _, plugin in studio.roblox_plugins(studio.roblox_dir()) do
				table.insert(plugins, plugin)
			end
			i += 1
		elseif value == "--plugin" then
			local file = args[i + 1] or fail("--plugin needs a plugin file (.rbxm, .rbxmx, .lua, .luau)")
			file = is_absolute(file) and file or (caller_dir .. "/" .. file)
			if not fs.isFile(file) then
				fail(`no plugin file at {file}`)
			end
			table.insert(plugins, file)
			i += 2
		elseif value == "--port" or value == "-p" then
			port = tonumber(args[i + 1]) or fail("--port needs a number")
			i += 2
		elseif value == "--project" then
			project_file = args[i + 1] or fail("--project needs a path")
			i += 2
		elseif value == "--rustudio" then
			rustudio_path = args[i + 1] or fail("--rustudio needs the path of the rustudio program")
			i += 2
		elseif value:sub(1, 1) == "-" then
			fail(`unknown option {value}. see: xenon help`)
		else
			place = value
			i += 1
		end
	end

	local function absolute(path: string): string
		return is_absolute(path) and path or (caller_dir .. "/" .. path)
	end
	project_file = absolute(project_file or "default.project.json")
	if not fs.isFile(project_file) then
		fail(`no project file at {project_file}\nrun it in your game folder, or pass it: xenon studio game.rbxl --project path/to/default.project.json`)
	end
	if place then
		place = absolute(place)
		if not fs.isFile(place) then
			fail(`no place file at {place}`)
		end
	else
		local found, why = studio.find_place((project_file:match("^(.*)[/\\]")))
		place = found or fail(why)
	end
	local rustudio = studio.find_rustudio(rustudio_path and absolute(rustudio_path))
	if not rustudio then
		fail("rustudio not found. get it from github.com/rustudio-org/rustudio/releases, or pass it: --rustudio path/to/rustudio")
	end

	local problem = studio.run({ place = place, project_file = project_file, port = port, view = view, rustudio = rustudio, plugins = plugins })
	if problem then
		fail(problem)
	end
end

local function init()
	local folder, display_name = nil, nil
	local i = 2
	while i <= #args do
		if args[i] == "--name" or args[i] == "-n" then
			display_name = args[i + 1] or fail("--name needs a value")
			i += 2
		else
			folder = args[i]
			i += 1
		end
	end
	local target = caller_dir
	if folder then
		target = is_absolute(folder) and folder or (caller_dir .. "/" .. folder)
	end
	target = (target:gsub("[/\\]+$", ""))
	local name = display_name or target:match("([^/\\]+)$") or "game"

	local ok, message, created = require("./src/init_project")(assets.template(), target, name)
	if not ok then
		fail(message)
	end
	print(`[xenon] {message} in {target}`)
	for _, file in created do
		print("  + " .. file:sub(#target + 2))
	end
	local steps = {
		"",
		"next:",
		folder and ("  cd " .. (folder:find(" ") and `"{folder}"` or folder)) or nil,
		"  rokit install      (wally)",
		"  xenon serve",
		"  studio: Plugins -> Xenon -> Connect",
		"  put your place id in placeIds in default.project.json",
	}
	local lines = {}
	for i = 1, 7 do
		if steps[i] then
			table.insert(lines, steps[i])
		end
	end
	print(table.concat(lines, "\n"))
end

local function get_info(port: number, rescan: boolean?)
	local asked, response = pcall(net.request, `http://localhost:{port}/info{rescan and "?rescan=1" or ""}`)
	if not asked then
		return nil, "none"
	end
	local decoded, info = pcall(serde.decode, "json", response.body)
	if response.ok and decoded and type(info) == "table" and info.session then
		return info
	end
	return nil, "other"
end

local function status()
	local port, as_json, wait, timeout = DEFAULT_PORT, false, false, 30
	local i = 2
	while i <= #args do
		local value = args[i]
		if value == "--port" or value == "-p" then
			port = tonumber(args[i + 1]) or fail("--port needs a number")
			i += 2
		elseif value == "--json" then
			as_json = true
			i += 1
		elseif value == "--wait" then
			wait = true
			i += 1
		elseif value == "--timeout" then
			timeout = tonumber(args[i + 1]) or fail("--timeout needs seconds")
			i += 2
		elseif tonumber(value) then
			port = tonumber(value) :: number
			i += 1
		else
			fail("usage: xenon status [--port N] [--json] [--wait [--timeout S]]")
		end
	end

	if as_json or wait then
		-- --wait: the server rescans first, so a file saved just before counts; then studio must reach that version
		local info, why = get_info(port, wait)
		local target = info and info.version
		local deadline = os.clock() + timeout
		-- studio has reached the target but keeps conflicts / skipped changes: waiting longer will not help
		local function stuck(p): boolean
			return p.connected == true and not p.pending_review and (p.applied_version or 0) >= target
				and ((p.conflicts or 0) > 0 or p.skipped_changes == true)
		end
		while wait and info and not (info.plugin and info.plugin.in_sync and info.plugin.applied_version >= target) do
			if os.clock() > deadline or (info.plugin and stuck(info.plugin)) then
				break
			end
			task.wait(0.25)
			info, why = get_info(port)
		end
		local plugin = info and info.plugin or { connected = false }
		local synced = info ~= nil and plugin.in_sync == true and (not wait or plugin.applied_version >= target)
		if as_json then
			print(serde.encode("json", {
				port = port,
				running = info ~= nil,
				not_xenon = why == "other" or nil,
				name = info and info.name,
				folder = info and info.folder,
				placeIds = info and info.placeIds,
				scripts = info and info.scripts,
				version = info and info.version,
				session = info and info.session,
				plugin = plugin,
				in_sync = synced,
				waited_for_version = wait and target or nil,
			}))
		elseif synced then
			print(`[xenon] studio is in sync (version {info.version})`)
		elseif not info then
			print(`[xenon] no xenon server on port {port}`)
		elseif not plugin.connected then
			print("[xenon] the studio plugin is not connected")
		elseif (plugin.conflicts or 0) > 0 then
			print(`[xenon] studio kept {plugin.conflicts} script(s) edited in Studio (conflicts). resolve them, or press Connect again to compare everything`)
		elseif plugin.skipped_changes then
			print("[xenon] changes were skipped in Studio. press Connect again (or save those files again) to bring them in")
		else
			print(`[xenon] studio is not in sync yet (pending review: {plugin.pending_review}, conflicts: {plugin.conflicts})`)
		end
		if not synced and (wait or not info) then
			process.exit(1)
		end
		return
	end

	local info, why = get_info(port)
	if info then
		print(`[xenon] port {port}: xenon is running "{info.name}" ({info.scripts} scripts)`)
		if info.folder then
			print(`  folder: {info.folder}`)
		end
		if info.placeIds and #info.placeIds > 0 then
			print(`  places: {table.concat(info.placeIds, ", ")}`)
		end
		local plugin = info.plugin or {}
		if plugin.connected then
			local auto = plugin.auto_accept and "Auto ON" or "Auto OFF"
			print(`  studio: connected, {plugin.in_sync and "in sync" or "not in sync"}, {auto}, last sync {plugin.last_sync_at or "-"}`)
		else
			print("  studio: plugin not connected")
		end
		return
	elseif why == "other" then
		print(`[xenon] port {port} is used by something that is not xenon. pick another: xenon serve --port {port + 1}`)
		process.exit(1)
	end

	-- nothing answered http: free, unless a non-http program holds it (binding tells)
	-- shortcut: a program bound only to 127.0.0.1 still reads as free (serve binds all interfaces), upgrade with a raw tcp connect if that bites
	local bound, handle = pcall(net.serve, port, function()
		return { status = 503, body = "" }
	end)
	if bound then
		handle.stop()
		print(`[xenon] port {port} is free: no xenon server running. start one: xenon serve`)
	else
		print(`[xenon] port {port} is used by another program (not xenon). pick another: xenon serve --port {port + 1}`)
		process.exit(1)
	end
end

local function write_sourcemap()
	local project_arg, output, watch, include_non_scripts = nil, "sourcemap.json", false, false
	local i = 2
	while i <= #args do
		local value = args[i]
		if value == "--output" or value == "-o" then
			output = args[i + 1] or fail("--output needs a path")
			i += 2
		elseif value == "--watch" then
			watch = true
			i += 1
		elseif value == "--include-non-scripts" then
			include_non_scripts = true
			i += 1
		else
			project_arg = value
			i += 1
		end
	end
	local project_file = project_arg or "default.project.json"
	if not is_absolute(project_file) then
		project_file = caller_dir .. "/" .. project_file
	end
	if not is_absolute(output) then
		output = caller_dir .. "/" .. output
	end
	if not fs.isFile(project_file) then
		fail(`no project file at {project_file}`)
	end

	local sourcemap = require("./src/sourcemap")
	local cache = {}
	local last = nil
	while true do
		local ok, text = pcall(function()
			return sourcemap.encode(sourcemap.build(project_file, include_non_scripts, cache))
		end)
		if not ok then
			if not watch then
				fail(`sourcemap failed: {text}`)
			end
			warn("[xenon] sourcemap failed: " .. tostring(text))
		elseif text ~= last then
			fs.writeFile(output, text)
			last = text
			print(`[xenon] wrote {output}`)
		end
		if not watch then
			return
		end
		task.wait(1)
	end
end

local function run_tests()
	local failed = 0
	for _, name in fs.readDir("tests") do
		if name:match("_test%.luau$") then
			local result = process.exec("lune", { "run", "tests/" .. name })
			local last = result.stdout:match("([^\n]+)\n*$") or ""
			print(`{result.ok and "ok  " or "FAIL"} {name}: {last}`)
			if not result.ok then
				failed += 1
				print(result.stdout .. result.stderr)
			end
		end
	end
	if failed > 0 then
		process.exit(1)
	end
end


local function run_update()
	local check = table.find(args, "--check") ~= nil
	local update = require("./src/update")
	local ok = update.run({
		version = VERSION,
		cwd = caller_dir,
		home = process.env.USERPROFILE or process.env.HOME,
		bundled = assets.bundled == true,
		check = check,
		latest = function()
			return update.latest(net)
		end,
		read = function(path)
			local found, text = pcall(fs.readFile, path)
			return found and text or nil
		end,
		write = fs.writeFile,
		exec = function(program, exec_args)
			-- rokit / the new xenon talk to the user directly; `version` is read back
			local capture = exec_args[1] == "version"
			local ran, result = pcall(process.exec, program, exec_args, {
				cwd = caller_dir,
				stdio = capture and "default" or "inherit",
			})
			if not ran then
				print(`[xenon] could not run {program}: {result}`)
				return { ok = false }
			end
			return { ok = result.ok, stdout = result.stdout }
		end,
		install_plugin = function()
			require("./src/build")(false)
		end,
		print = print,
	})
	if not ok then
		process.exit(1)
	end
end


-- MAIN -------------------------

if command == "init" then
	init()
elseif command == "serve" then
	serve()
elseif command == "studio" then
	open_studio()
elseif command == "sourcemap" then
	write_sourcemap()
elseif command == "status" then
	status()
elseif command == "update" then
	run_update()
elseif command == "plugin" then
	require("./src/build")(false)
elseif command == "build" or command == "test" then
	if assets.bundled then
		fail(`"{command}" needs the xenon source folder. to install the plugin: xenon plugin`)
	end
	if command == "build" then
		require("./src/build")(true)
	else
		run_tests()
	end
elseif command == "version" or command == "--version" or command == "-v" then
	print("xenon " .. VERSION)
elseif command == "help" or command == "--help" or command == "-h" then
	print(HELP)
else
	print(`[xenon] unknown command "{command}"\n`)
	print(HELP)
	process.exit(1)
end
