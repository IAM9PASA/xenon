-- xenon studio: opens a place in rustudio (github.com/rustudio-org/rustudio) without a window, synced with
-- this project and driven by an ai through rustudio's mcp server.
-- light (default): nothing is drawn. --view: drawn off screen, so screenshots work, needs far more memory.
-- a record per run is kept in the temp folder, `--list` and `--stop` go by those.
-- opening is done one thing at a time (rustudio alone would download studio's files, open the place and load
-- every plugin in the same second): studio's files first, then one place at a time, only the plugins asked for.
-- a rustudio that crashes while opening is started once more with less

local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local plugin_model = require("./plugin_model")

local FIRST_PORT = 34872
local FIRST_MCP_PORT = 44755
local PORT_TRIES = 100
local START_SECONDS = 180
local SETTLE_SECONDS = 4 -- after a place opened, before the next one may start
local EARLY_CRASH_SECONDS = 60 -- closing by itself this soon counts as a crash while opening
local LOCK_STALE_SECONDS = 10

-- the second try after a crash: cheapest pictures
local LOW_GRAPHICS = {
	RUSTUDIO_PERF_QUALITY = "manual",
	RUSTUDIO_PERF_RESOLUTION = "50",
	RUSTUDIO_PERF_DETAIL = "low",
	RUSTUDIO_PERF_SSAO = "off",
	RUSTUDIO_PERF_SHADOWS = "off",
	RUSTUDIO_PERF_GRASS = "off",
	RUSTUDIO_PERF_BLOOM = "off",
}

local env = process.env
local windows = process.os == "windows"
local home = env.USERPROFILE or env.HOME or "."

local studio = {}


-- FUNCTIONS -------------------------

local function temp_dir(): string
	local base = env.TEMP or env.TMPDIR or "/tmp"
	return (base:gsub("[/\\]+$", "")) .. "/xenon"
end

-- rustudio's own folders. config: mcp settings (the token). cache: one json per open window, crash reports.
-- data: studio's files it downloaded
local function rustudio_dirs(): { config: string, cache: string, data: string }
	if windows then
		local app_data = `{env.LOCALAPPDATA}/rustudio`
		return { config = `{env.APPDATA}/rustudio`, cache = app_data, data = app_data }
	elseif process.os == "macos" then
		local support = `{home}/Library/Application Support/rustudio`
		return { config = support, cache = `{home}/Library/Caches/rustudio`, data = support }
	end
	return {
		config = `{env.XDG_CONFIG_HOME or home .. "/.config"}/rustudio`,
		cache = `{env.XDG_CACHE_HOME or home .. "/.cache"}/rustudio`,
		data = `{home}/.local/share/rustudio`,
	}
end

local function read_json_files(dir: string): { [string]: any }
	local out = {}
	if fs.isDir(dir) then
		for _, name in fs.readDir(dir) do
			if name:match("%.json$") then
				-- a file can go away or be half written while we read
				local ok, value = pcall(function()
					return serde.decode("json", fs.readFile(dir .. "/" .. name))
				end)
				if ok and type(value) == "table" then
					out[dir .. "/" .. name] = value
				end
			end
		end
	end
	return out
end

-- the closing run and `--stop` can both remove the same file, whoever is second finds it gone
local function forget(file: string)
	pcall(fs.removeFile, file)
end

-- the only place file in a folder. nil + why when there is none or several
function studio.find_place(dir: string): (string?, string?)
	local places = {}
	for _, name in fs.readDir(dir) do
		if name:lower():match("%.rbxlx?$") then
			table.insert(places, name)
		end
	end
	if #places == 1 then
		return dir .. "/" .. places[1]
	elseif #places == 0 then
		return nil, `no .rbxl in {dir}. pass one: xenon studio path/to/game.rbxl`
	end
	table.sort(places)
	return nil, `several places in {dir}: {table.concat(places, ", ")}. pick one: xenon studio {places[1]}`
end

function studio.find_rustudio(given: string?): string?
	local candidates = { given or env.RUSTUDIO }
	if #candidates == 0 then
		local found = process.exec(windows and "where" or "which", { "rustudio" })
		candidates = {
			found.ok and found.stdout:match("[^\r\n]+") or "",
			windows and `{env.LOCALAPPDATA}/Programs/rustudio/rustudio.exe` or home .. "/.local/bin/rustudio",
			"/Applications/rustudio.app/Contents/MacOS/rustudio",
		}
	end
	for _, path in candidates do
		if path ~= "" and fs.isFile(path) then
			return path
		end
	end
	return nil
end

-- first port nothing listens on. taken: ports we already know are used
function studio.free_port(first: number, taken: { [number]: boolean }): number?
	for port = first, first + PORT_TRIES do
		if not taken[port] then
			local bound, handle = pcall(net.serve, port, function()
				return { status = 503, body = "" }
			end)
			if bound then
				handle.stop()
				task.wait(0.1) -- lune lets go of the port a moment later, the real server needs it next
				return port
			end
		end
	end
	return nil
end

-- plugins: files, or "<asset id>:<file>" for one installed from the creator store
function studio.arguments(place: string, plugin_file: string, view: boolean, plugins: { string }?): { string }
	local out = { place, view and "--headless" or "--no-render", "--no-ui", "--plugin", plugin_file }
	for _, plugin in plugins or {} do
		table.insert(out, plugin:match("^%d+:") and "--installed-plugin" or "--plugin")
		table.insert(out, plugin)
	end
	return out
end

local function read_dir(dir: string): { string }
	local names = fs.isDir(dir) and fs.readDir(dir) or {}
	table.sort(names)
	return names
end

-- the plugins roblox studio has on this computer. rustudio never looks there by itself.
-- roblox_dir: the folder with Plugins and <user id>/InstalledPlugins/<asset id>/<version>/Plugin.rbxm
-- an installed Xenon is left out, `xenon studio` brings its own
function studio.roblox_plugins(roblox_dir: string): { string }
	local out = {}
	for _, name in read_dir(roblox_dir .. "/Plugins") do
		local lower = name:lower()
		if (lower:match("%.rbxmx?$") or lower:match("%.luau?$")) and not lower:match("^xenon") then
			table.insert(out, `{roblox_dir}/Plugins/{name}`)
		end
	end
	local seen = {}
	for _, user in read_dir(roblox_dir) do
		local installed = `{roblox_dir}/{user}/InstalledPlugins`
		for _, asset_id in user:match("^%d+$") and read_dir(installed) or {} do
			local newest = 0
			for _, version in asset_id:match("^%d+$") and read_dir(`{installed}/{asset_id}`) or {} do
				-- settings.json lies beside the version folders, looking inside a file is an error
				if version:match("^%d+$") and fs.isFile(`{installed}/{asset_id}/{version}/Plugin.rbxm`) then
					newest = math.max(newest, tonumber(version) or 0)
				end
			end
			if newest > 0 and not seen[asset_id] then
				seen[asset_id] = true
				table.insert(out, `{asset_id}:{installed}/{asset_id}/{string.format("%.0f", newest)}/Plugin.rbxm`)
			end
		end
	end
	return out
end

function studio.roblox_dir(): string
	return windows and `{env.LOCALAPPDATA}/Roblox` or `{home}/Documents/Roblox`
end

-- is that pid still a rustudio (pids get reused, so never trust the number alone)
local function is_rustudio(pid: number): boolean
	local result
	if windows then
		result = process.exec("tasklist", { "/FI", `PID eq {pid}`, "/FO", "CSV", "/NH" })
	else
		result = process.exec("ps", { "-p", tostring(pid), "-o", "comm=" })
	end
	return result.ok and result.stdout:lower():find("rustudio", 1, true) ~= nil
end

-- the runs xenon started that are still alive
local function runs(): { [string]: any }
	local out = {}
	for file, run in read_json_files(temp_dir()) do
		if type(run.pid) == "number" and is_rustudio(run.pid) then
			out[file] = run
		else
			forget(file)
		end
	end
	return out
end

function studio.list()
	local count = 0
	for _, run in runs() do
		count += 1
		print(`  pid {run.pid}  {run.view and "view " or "light"}  {run.place}`)
	end
	print(count == 0 and "[xenon] no place is open" or `[xenon] {count} open. close one: xenon studio --stop <pid>   all: xenon studio --stop all`)
end

function studio.stop(which: string): boolean
	local sessions_dir = rustudio_dirs().cache .. "/mcp/sessions"
	local count = 0
	for file, run in runs() do
		if which == "all" or tostring(run.pid) == which then
			local pid = tostring(run.pid)
			forget(file) -- first: the run that opened it sees no record and knows this was no crash
			local result = windows and process.exec("taskkill", { "/PID", pid, "/F" }) or process.exec("kill", { pid })
			if result.ok then
				count += 1
				-- a killed rustudio leaves its window entry, the mcp bridge would still offer it
				forget(`{sessions_dir}/{pid}.json`)
				print(`[xenon] closed {run.place}`)
			else
				fs.writeFile(file, serde.encode("json", run))
				print(`[xenon] could not close pid {pid}: {result.stderr}`)
			end
		end
	end
	if count == 0 then
		print("[xenon] nothing closed. see what is open: xenon studio --list")
	end
	return count > 0
end

-- one place opens at a time, also across terminals. returns the function that lets the next one go
local function wait_for_turn(): () -> ()
	local lock = temp_dir() .. "/opening.lock"
	local told = false
	while true do
		local ok, beat = pcall(fs.readFile, lock)
		if not ok or os.time() - (tonumber(beat) or 0) > LOCK_STALE_SECONDS then
			break
		end
		if not told then
			told = true
			print("[xenon] another place is still opening, waiting for it")
		end
		task.wait(0.5)
	end
	local held = true
	fs.writeFile(lock, tostring(os.time()))
	task.spawn(function()
		while held do
			task.wait(2)
			if held then
				fs.writeFile(lock, tostring(os.time())) -- a closed terminal stops beating, so the lock never sticks
			end
		end
	end)
	return function()
		if held then
			held = false
			forget(lock)
		end
	end
end

-- first run on this computer: studio's own files (about 60 MB) before anything else is open
local function get_studio_files(rustudio: string, data_dir: string)
	local folder = env.RUSTUDIO_STUDIO_DOWNLOAD_DIR or data_dir .. "/studio"
	if env.RUSTUDIO_STUDIO_DIR or env.RUSTUDIO_NO_STUDIO_FETCH or fs.isFile(folder .. "/.rustudio-studio-version") then
		return
	end
	print("[xenon] first run: downloading Studio's own files (about 60 MB), this happens once")
	local result = process.exec(rustudio, { "--install-studio-content" })
	if result.ok then
		print("[xenon] Studio's files are ready")
	else
		print(`[xenon] could not get them, opening without (default character, sounds and textures are missing). next run tries again\n{result.stderr:sub(-500)}`)
	end
end

local function crash_reports(cache_dir: string): { [string]: boolean }
	local out = {}
	for _, name in read_dir(cache_dir .. "/crash") do
		out[`{cache_dir}/crash/{name}`] = true
	end
	return out
end

type Options = {
	place: string,
	project_file: string,
	port: number?,
	view: boolean,
	rustudio: string,
	plugins: { string }?, -- besides xenon's own, see studio.arguments
}

-- blocks until rustudio closes. returns an error message when it can't start
function studio.run(options: Options): string?
	local dirs = rustudio_dirs()
	local sessions_dir = dirs.cache .. "/mcp/sessions"
	if not fs.isDir(temp_dir()) then
		fs.writeDir(temp_dir())
	end
	local next_may_open = wait_for_turn()
	get_studio_files(options.rustudio, dirs.data)

	local taken = {}
	for _, run in runs() do
		taken[run.port] = true
		if run.place == options.place then
			print(`[xenon] note: this place is already open (pid {run.pid}). close it: xenon studio --stop {run.pid}`)
		end
	end
	for _, window in read_json_files(sessions_dir) do
		taken[window.port or 0] = true
	end
	local port = options.port or studio.free_port(FIRST_PORT, taken)
	local mcp_port = studio.free_port(FIRST_MCP_PORT, taken)
	if not port or not mcp_port then
		next_may_open()
		return "no free port found"
	end

	local plugin_file = `{temp_dir()}/xenon_{port}.rbxm`
	fs.writeFile(plugin_file, plugin_model({ port = port }))

	-- one rustudio from start to end. opened: its mcp server came up. crashed: closed by itself while opening
	local function open(plugins: { string }, extra_env: { [string]: string }): (boolean, boolean)
		local child_env = table.clone(env)
		for name, value in extra_env do
			child_env[name] = value
		end
		child_env.RUSTUDIO_MCP = tostring(mcp_port)
		-- the normal settings file, so `rustudio mcp` finds the same token. runs without a window skip it otherwise
		child_env.RUSTUDIO_MCP_SETTINGS = env.RUSTUDIO_MCP_SETTINGS or dirs.config .. "/mcp.json"
		child_env.RUSTUDIO_NO_STUDIO_FETCH = "1" -- get_studio_files did it
		child_env.RUSTUDIO_NO_INSTALLED_PLUGINS = "1" -- only the ones asked for, and never a second xenon

		local reports_before = crash_reports(dirs.cache)
		local started_at = os.clock()
		local started, child = pcall(process.create, options.rustudio, studio.arguments(options.place, plugin_file, options.view, plugins), { env = child_env })
		if not started then
			print(`[xenon] could not run {options.rustudio}: {child}`)
			process.exit(1)
		end

		-- the pipes must be read or rustudio stops once they are full. the end is shown if it fails
		local tail = ""
		for _, stream in { child.stdout, child.stderr } do
			task.spawn(function()
				while true do
					local ok, chunk = pcall(stream.read, stream)
					if not ok or not chunk or chunk == "" then
						return
					end
					tail = (tail .. chunk):sub(-2000)
				end
			end)
		end

		local record_file, pid, closed = nil, nil, false
		task.spawn(function()
			while not closed and os.clock() - started_at < START_SECONDS do
				for _, window in read_json_files(sessions_dir) do
					if window.port == mcp_port then
						pid = window.pid
						record_file = `{temp_dir()}/studio_{pid}.json`
						fs.writeFile(record_file, serde.encode("json", {
							pid = pid, port = port, mcp_port = mcp_port, place = options.place, view = options.view,
						}))
						print(`[xenon] {options.place} is open without a window (pid {pid}, {options.view and "view" or "light, no pictures"}, {#plugins} other plugin(s))`)
						print("[xenon] claude code, once per computer:")
						print(`  claude mcp add --scope user rustudio -- "{options.rustudio}" mcp`)
						print("[xenon] edits made by the ai are only in memory until it calls save_place")
						print(`[xenon] close it: xenon studio --stop {pid}   (Ctrl+C here only stops the sync on windows)`)
						task.wait(SETTLE_SECONDS)
						next_may_open()
						return
					end
				end
				task.wait(0.25)
			end
			if not closed then
				print(`[xenon] rustudio did not open its mcp server in {START_SECONDS} s`)
				next_may_open()
			end
		end)

		local status = child:status()
		closed = true
		local stopped = record_file ~= nil and not fs.isFile(record_file) -- by `--stop`
		if record_file then
			forget(record_file)
			forget(`{sessions_dir}/{pid}.json`)
		end
		local crashed = not status.ok and not stopped
		print(`[xenon] rustudio {crashed and "crashed" or "closed"} (code {status.code})`)
		if crashed then
			if tail ~= "" then
				print(tail)
			end
			for file in crash_reports(dirs.cache) do
				if not reports_before[file] then
					print(`[xenon] crash report: {file}`)
				end
			end
		end
		return record_file ~= nil, crashed and os.clock() - started_at < EARLY_CRASH_SECONDS
	end

	require("./server").start(options.project_file, port, function()
		local plugins = options.plugins or {}
		local opened, crashed = open(plugins, {})
		if crashed then
			print(`[xenon] trying once more{#plugins > 0 and ", without the other plugins" or ""}{options.view and ", with the lowest graphics" or ""}`)
			task.wait(2)
			opened = open({}, options.view and LOW_GRAPHICS or {})
		end
		next_may_open()
		process.exit(opened and 0 or 1)
	end)
	return nil
end

return studio
