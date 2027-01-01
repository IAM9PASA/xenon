-- xenon cli. from a source checkout it runs through bin/xenon(.cmd), which sets XENON_CWD to the folder
-- you called it from. the release exe (tools/bundle.luau + lune build) runs in your folder directly.
--   xenon init [folder]                     new project from template/ (folder must be new or empty)
--   xenon plugin                            install the studio plugin
--   xenon plugin --headless --port N [--out F]   plugin file that connects by itself (studio without a window)
--   xenon status [--port N] [--json] [--wait [--timeout S]]   server + studio sync state (scripts: --json / --wait)
--   xenon sourcemap [project.json] [--output F] [--watch] [--include-non-scripts]   sourcemap.json for luau-lsp
--   xenon serve [project.json] [--port N]   sync that project to studio (default: ./default.project.json, port 34872)
--   xenon update [--check]                  newest xenon from github (through rokit) + its studio plugin
--   xenon commit "message" [--check] [--mine] [--port N]   commit + push on top of teammates' work, no git pull
--   xenon build                             build + install the studio plugin
--   xenon test                              run the tests
--   xenon version | help

-- SERVICES -------------------------

local fs = require("@lune/fs")
local process = require("@lune/process")
local net = require("@lune/net")
local task = require("@lune/task")
local serde = require("@lune/serde")
local datetime = require("@lune/datetime")

local assets = require("./src/assets")


-- VARIABLES -------------------------

local VERSION = "0.14.0"
local DEFAULT_PORT = 34872
assets.version = VERSION -- the plugin and /info say it too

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
      --headless --port N [--out F]       write a plugin file that connects by itself (default xenon-headless.rbxm)
  xenon status [--port N]                 is a xenon server running on that port, for which project
      --json                              machine-readable: server + plugin state (connected, auto, in_sync)
      --wait [--timeout S]                wait until studio has every file change (exit 1 on timeout, default 30)
  xenon sourcemap [project.json]          write sourcemap.json for luau-lsp (same mapping as serve)
      --output F  --watch  --include-non-scripts
  xenon commit "what changed"             commit everything and push, also when a teammate pushed first
      --check                             only show what would be committed
      --mine                              use your version of the files it stopped at
      --port N                            the port xenon serve uses (default 34872)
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

local function plugin()
	local headless, port, out = false, nil, "xenon-headless.rbxm"
	local i = 2
	while i <= #args do
		local value = args[i]
		if value == "--headless" then
			headless = true
			i += 1
		elseif value == "--port" or value == "-p" then
			port = tonumber(args[i + 1]) or fail("--port needs a number")
			i += 2
		elseif value == "--out" or value == "-o" then
			out = args[i + 1] or fail("--out needs a path")
			i += 2
		else
			fail("usage: xenon plugin [--headless --port N [--out F]]")
		end
	end
	if not headless then
		if #args > 1 then
			fail("--port and --out only work with --headless")
		end
		require("./src/build")(false)
		return
	end
	-- no default port: it syncs without asking, so the project must be picked on purpose
	if not port or port % 1 ~= 0 or port < 1 or port > 65535 then
		fail("--headless needs --port N (1-65535), the port of the xenon serve it should connect to")
	end
	if not is_absolute(out) then
		out = caller_dir .. "/" .. out
	end
	require("./src/build")(false, { port = port, out = out })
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

-- the scripts behind `conflicts` and what was only changed in studio
local function print_studio_files(plugin)
	local function when(iso): string
		return iso and datetime.fromIsoDate(iso):formatLocalTime("%Y-%m-%d %H:%M") or "before it connected"
	end
	for _, item in plugin.conflict_files or {} do
		local disk = item.file and `file {when(item.disk_changed_at)}` or "file deleted"
		print(`  conflict:       {item.file or item.key}  ({disk}, Studio {when(item.studio_changed_at)})`)
	end
	for _, item in plugin.studio_only_changes or {} do
		print(`  only in Studio: {item.file or item.key}  ({item.kind == "new" and "no file yet" or "edited"}, {when(item.studio_changed_at)})`)
	end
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
			print(`[xenon] studio kept {plugin.conflicts} script(s) edited in Studio and on disk (conflicts). make both the same and it goes on by itself`)
		elseif plugin.skipped_changes then
			print("[xenon] changes were skipped in Studio. press Connect again (or save those files again) to bring them in")
		else
			print(`[xenon] studio is not in sync yet (pending review: {plugin.pending_review}, conflicts: {plugin.conflicts})`)
		end
		if not as_json and plugin.connected then
			print_studio_files(plugin)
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
			print_studio_files(plugin)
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


local function run_commit()
	local words, check, mine, port = {}, false, false, DEFAULT_PORT
	local i = 2
	while i <= #args do
		local value = args[i]
		if value == "--check" then
			check = true
		elseif value == "--mine" then
			mine = true
		elseif value == "--port" or value == "-p" then
			port = tonumber(args[i + 1]) or fail("--port needs a number")
			i += 1
		elseif value == "-m" or value == "--message" then
			-- the message follows, as in git
		elseif value:sub(1, 1) == "-" and #words == 0 then
			fail(`unknown option {value}. see: xenon help`)
		else
			table.insert(words, value) -- also without quotes: xenon commit shop fix
		end
		i += 1
	end
	local ok = require("./src/commit").run({
		cwd = caller_dir,
		message = table.concat(words, " "),
		check = check,
		mine = mine,
		info = function()
			return (get_info(port, true))
		end,
		exec = function(git_args, options)
			return process.exec("git", git_args, options)
		end,
		sleep = task.wait,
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
elseif command == "sourcemap" then
	write_sourcemap()
elseif command == "status" then
	status()
elseif command == "commit" then
	run_commit()
elseif command == "update" then
	run_update()
elseif command == "plugin" then
	plugin()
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
