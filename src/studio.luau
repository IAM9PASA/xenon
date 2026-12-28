-- xenon studio: opens a place in rustudio (github.com/rustudio-org/rustudio) without a window, synced with
-- this project and driven by an ai through rustudio's mcp server.
-- light (default): nothing is drawn. --view: drawn off screen, so screenshots work, needs far more memory.
-- a record per run is kept in the temp folder, `--list` and `--stop` go by those

local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local plugin_model = require("./plugin_model")

local FIRST_PORT = 34872
local FIRST_MCP_PORT = 44755
local PORT_TRIES = 100
local START_SECONDS = 60

local env = process.env
local windows = process.os == "windows"
local home = env.USERPROFILE or env.HOME or "."

local studio = {}


-- FUNCTIONS -------------------------

local function temp_dir(): string
	local base = env.TEMP or env.TMPDIR or "/tmp"
	return (base:gsub("[/\\]+$", "")) .. "/xenon"
end

-- where rustudio keeps its mcp settings (the token) and one json per open window
local function rustudio_dirs(): (string, string)
	if windows then
		return `{env.APPDATA}/rustudio`, `{env.LOCALAPPDATA}/rustudio/mcp/sessions`
	elseif process.os == "macos" then
		return `{home}/Library/Application Support/rustudio`, `{home}/Library/Caches/rustudio/mcp/sessions`
	end
	return `{env.XDG_CONFIG_HOME or home .. "/.config"}/rustudio`, `{env.XDG_CACHE_HOME or home .. "/.cache"}/rustudio/mcp/sessions`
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

function studio.arguments(place: string, plugin_file: string, view: boolean): { string }
	return { place, view and "--headless" or "--no-render", "--no-ui", "--plugin", plugin_file }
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
	local _, sessions_dir = rustudio_dirs()
	local count = 0
	for file, run in runs() do
		if which == "all" or tostring(run.pid) == which then
			local pid = tostring(run.pid)
			local result = windows and process.exec("taskkill", { "/PID", pid, "/F" }) or process.exec("kill", { pid })
			if result.ok then
				count += 1
				forget(file)
				-- a killed rustudio leaves its window entry, the mcp bridge would still offer it
				forget(`{sessions_dir}/{pid}.json`)
				print(`[xenon] closed {run.place}`)
			else
				print(`[xenon] could not close pid {pid}: {result.stderr}`)
			end
		end
	end
	if count == 0 then
		print("[xenon] nothing closed. see what is open: xenon studio --list")
	end
	return count > 0
end

type Options = { place: string, project_file: string, port: number?, view: boolean, rustudio: string }

-- blocks until rustudio closes. returns an error message when it can't start
function studio.run(options: Options): string?
	local config_dir, sessions_dir = rustudio_dirs()
	local open_runs = runs()
	local taken = {}
	for _, run in open_runs do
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
		return "no free port found"
	end

	if not fs.isDir(temp_dir()) then
		fs.writeDir(temp_dir())
	end
	local plugin_file = `{temp_dir()}/xenon_{port}.rbxm`
	fs.writeFile(plugin_file, plugin_model({ port = port }))

	local function open()
		local child_env = table.clone(env)
		child_env.RUSTUDIO_MCP = tostring(mcp_port)
		-- the normal settings file, so `rustudio mcp` finds the same token. runs without a window skip it otherwise
		child_env.RUSTUDIO_MCP_SETTINGS = env.RUSTUDIO_MCP_SETTINGS or config_dir .. "/mcp.json"

		local started, child = pcall(process.create, options.rustudio, studio.arguments(options.place, plugin_file, options.view), { env = child_env })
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

		local record_file = nil
		task.spawn(function()
			local deadline = os.clock() + START_SECONDS
			while os.clock() < deadline do
				for _, window in read_json_files(sessions_dir) do
					if window.port == mcp_port then
						record_file = `{temp_dir()}/studio_{window.pid}.json`
						fs.writeFile(record_file, serde.encode("json", {
							pid = window.pid, port = port, mcp_port = mcp_port, place = options.place, view = options.view,
						}))
						print(`[xenon] {options.place} is open without a window (pid {window.pid}, {options.view and "view" or "light, no pictures"})`)
						print("[xenon] claude code, once per computer:")
						print(`  claude mcp add --scope user rustudio -- "{options.rustudio}" mcp`)
						print("[xenon] edits made by the ai are only in memory until it calls save_place")
						print(`[xenon] close it: xenon studio --stop {window.pid}   (Ctrl+C here only stops the sync on windows)`)
						return
					end
				end
				task.wait(0.25)
			end
			print(`[xenon] rustudio did not open its mcp server in {START_SECONDS} s`)
		end)

		local status = child:status()
		if record_file then
			forget(record_file)
		end
		if not status.ok and tail ~= "" and not record_file then
			print(tail)
		end
		print(`[xenon] rustudio closed (code {status.code})`)
		process.exit(record_file and 0 or 1)
	end

	require("./server").start(options.project_file, port, open)
	return nil
end

return studio
