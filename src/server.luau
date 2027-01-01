-- xenon server: watches the project's files and serves them to the studio plugin.
-- started by the cli:  xenon serve [project.json] [--port N]   (see xenon.luau)
-- api (json, localhost only):
--   GET  /info              { xenon (version of xenon), name, placeIds, version, session, scripts, folder, dirs }   dirs: mapped folders
--   GET  /snapshot          { version, entries = [{ key, path, class, hash, disabled, folder }] }   no sources
--   POST /sources {keys}    { [key] = source | model tree | true (folder) }
--   POST /pull {items}      studio scripts -> files, see src/pull.luau
--   POST /studio {items}    scripts the plugin sees differ: [{ key, kind = conflict | edited | new, at? }], for /info
--   POST /team {...}        team mode: base, writes, trash, see src/team.luau
--   GET  /changes?since=N   { version, resync?, changes = [{ version, kind, entry(+source) }] }
-- files removed on disk are reported as "remove", the plugin decides. only team mode takes files away (to .xenon/trash)
-- models (.rbxm / .model.json / .txt) come back from /sources as instance trees, scripts as source strings

-- SERVICES -------------------------

local fs = require("@lune/fs")
local net = require("@lune/net")
local serde = require("@lune/serde")
local task = require("@lune/task")
local process = require("@lune/process")
local datetime = require("@lune/datetime")


-- MODULES -------------------------

local assets = require("./assets")
local mapping = require("./mapping")
local pull = require("./pull")
local team = require("./team")


-- VARIABLES -------------------------

local POLL_SECONDS = 1
local MAX_LOG = 2000
local REMOVE_AFTER = 5 -- rescans (~5 s) a file must stay gone before it is reported deleted

local project -- set by server.start
local cache = {}
local current = {} -- key -> entry
local version = 0
local session = tostring(os.time()) .. "-" .. tostring(math.random(100000, 999999)) -- new id every server start
local log = {} -- { version, kind, entry }
local missing = {} -- key -> { entry, scans }: gone from disk, not reported yet
local team_state = nil -- .xenon/team.json, loaded when a team mode plugin connects
local locked_cache = {} -- file -> may not be written by team mode (reset by every rescan)
local plugin_state = nil -- last state a connected plugin reported with its poll (see plugin_info)
local studio_report = {} -- last POST /studio
local PLUGIN_TIMEOUT = 10 -- seconds without a poll before the plugin counts as disconnected (plus 2x its poll interval)

-- the plugin polls every `poll` seconds (setting, up to 10) and pauses polling while it applies a big sync
local function plugin_timeout(poll: number?): number
	return PLUGIN_TIMEOUT + 2 * math.clamp(poll or 0, 0, 60)
end


-- FUNCTIONS -------------------------

local function index(list)
	local map = {}
	for _, entry in list do
		map[entry.key] = entry
	end
	return map
end

-- wally packages, data modules: team mode never writes these files
local function is_locked(entry): boolean?
	if entry.folder or entry.model or not entry.file then
		return nil
	end
	if locked_cache[entry.file] == nil then
		locked_cache[entry.file] = team.locked(project, entry) ~= nil
	end
	return locked_cache[entry.file] or nil
end

local function public(entry, with_source: boolean?)
	return {
		key = entry.key,
		path = entry.path,
		class = entry.class,
		hash = entry.hash,
		disabled = entry.disabled,
		run_context = entry.run_context,
		folder = entry.folder,
		model = entry.model ~= nil or nil,
		data = entry.data,
		locked = is_locked(entry),
		source = with_source and entry.source or nil,
		tree = with_source and entry.model or nil,
	}
end

local function record(kind: string, entry)
	version += 1
	table.insert(log, { version = version, kind = kind, entry = entry })
	if #log > MAX_LOG then
		table.remove(log, 1)
	end
end

local function rescan()
	locked_cache = {}
	local fresh = index(mapping.snapshot(project, cache))

	local changed = {}
	for key, entry in fresh do
		-- back within the grace time: compare with what it was before it went missing
		local old = current[key] or (missing[key] and missing[key].entry)
		missing[key] = nil
		if not old then
			table.insert(changed, { kind = "create", entry = entry })
		elseif entry.hash ~= old.hash or entry.class ~= old.class or entry.disabled ~= old.disabled or entry.run_context ~= old.run_context then
			table.insert(changed, { kind = "update", entry = entry })
		end
	end
	-- parents before children, so the plugin never has to guess a container (only the changes are sorted)
	table.sort(changed, function(a, b)
		if #a.entry.path ~= #b.entry.path then
			return #a.entry.path < #b.entry.path
		end
		return a.entry.key < b.entry.key
	end)
	for _, change in changed do
		record(change.kind, change.entry)
	end

	-- a file counts as deleted only after REMOVE_AFTER rescans in a row without it.
	-- `wally install` wipes Packages/ and refills it over a few seconds, editors save by rename
	for key, entry in current do
		if not fresh[key] then
			missing[key] = { entry = entry, scans = 0 }
		end
	end
	for key, item in missing do
		item.scans += 1
		if item.scans >= REMOVE_AFTER then
			record("remove", item.entry)
			missing[key] = nil
		end
	end

	current = fresh
end

local function json(data, status: number?)
	return {
		status = status or 200,
		headers = { ["Content-Type"] = "application/json" },
		body = serde.encode("json", data),
	}
end

-- the plugin sends its state with every poll: plugin=1&applied=N&pending=0|1&behind=0|1&auto=0|1&poll=S&...
local function note_plugin(query)
	if not query or query.plugin ~= "1" then
		return
	end
	local applied = tonumber(query.applied) or 0
	local previous = plugin_state
	plugin_state = {
		seen = os.time(),
		applied = applied,
		pending = query.pending == "1",
		behind = query.behind == "1",
		auto_accept = query.auto == "1",
		auto_apply = query.auto_apply == "1",
		conflicts = tonumber(query.conflicts) or 0,
		poll = tonumber(query.poll),
		place_id = tonumber(query.place),
		team = query.team == "1",
		team_busy = query.busy == "1",
		last_sync_at = previous and previous.last_sync_at,
	}
	if not previous or applied ~= previous.applied then
		plugin_state.last_sync_at = datetime.now():toIsoDate()
	end
end

local function iso(seconds: number?): string?
	return seconds and datetime.fromUnixTimestamp(seconds):toIsoDate() or nil
end

-- names for `xenon status`: file, and when each side changed (studio: when the plugin saw it, nil = before it connected)
local function report_list(conflicts: boolean)
	local out = {}
	for _, item in studio_report do
		if (item.kind == "conflict") ~= conflicts then
			continue
		end
		local entry = current[item.key]
		local file = entry and entry.file
		local ok, meta = pcall(fs.metadata, file or "")
		table.insert(out, {
			key = item.key,
			kind = not conflicts and item.kind or nil,
			file = file and (file:sub(#project.base_dir + 2):gsub("\\", "/")) or nil,
			disk_changed_at = file and ok and meta.modifiedAt and iso(meta.modifiedAt.unixTimestamp) or nil,
			studio_changed_at = iso(item.at),
		})
	end
	return out
end

-- what `xenon status` shows about the studio side. in_sync: studio has every change up to `version`
local function plugin_info()
	local state = plugin_state
	if not state then
		return { connected = false }
	end
	local connected = os.time() - state.seen <= plugin_timeout(state.poll)
	return {
		connected = connected,
		seconds_since_poll = os.time() - state.seen,
		applied_version = state.applied,
		pending_review = state.pending,
		skipped_changes = state.behind,
		auto_accept = state.auto_accept,
		auto_apply = state.auto_apply,
		conflicts = state.conflicts,
		conflict_files = report_list(true),
		studio_only_changes = report_list(false), -- not part of in_sync: studio has every file, it has more
		place_id = state.place_id,
		team = state.team,
		team_busy = state.team_busy,
		last_sync_at = state.last_sync_at,
		-- conflicts / skipped changes: studio keeps something that differs from disk, so it does not match
		in_sync = connected and not state.pending and not state.behind and state.conflicts == 0 and state.applied >= version,
	}
end

local function handle(request)
	local path = request.path
	note_plugin(request.query)

	if path == "/info" then
		if request.query and request.query.rescan == "1" then
			rescan() -- a file saved a moment ago is counted before answering (xenon status --wait)
		end
		local scripts = 0
		for _, entry in current do
			if not entry.folder then
				scripts += 1
			end
		end
		local dirs = {}
		for _, root in project.roots do
			table.insert(dirs, (root.dir:sub(#project.base_dir + 2)))
		end
		return json({
			xenon = assets.version,
			name = project.name,
			placeIds = project.place_ids,
			version = version,
			session = session,
			scripts = scripts,
			folder = project.base_dir,
			dirs = dirs,
			plugin = plugin_info(),
		})
	end

	if path == "/snapshot" then
		-- parents before children so the plugin can create containers first
		local list = {}
		for _, entry in current do
			table.insert(list, public(entry))
		end
		table.sort(list, function(a, b)
			if #a.path ~= #b.path then
				return #a.path < #b.path
			end
			return a.key < b.key
		end)
		local roots = {}
		for _, root in project.roots do
			table.insert(roots, root.path)
		end
		return json({ version = version, session = session, roots = roots, entries = list })
	end

	if path == "/sources" and request.method == "POST" then
		local ok, body = pcall(serde.decode, "json", request.body)
		if not ok or type(body) ~= "table" or type(body.keys) ~= "table" then
			return json({ error = "expected { keys = [...] }" }, 400)
		end
		-- scripts -> source string, models -> instance tree table
		local out = {}
		for _, key in body.keys do
			local entry = current[key]
			if entry then
				out[key] = entry.source or entry.model or (entry.folder and true) or nil -- true: folder still on disk
			end
		end
		return json(out)
	end

	if path == "/pull" and request.method == "POST" then
		local ok, body = pcall(serde.decode, "json", request.body)
		if not ok or type(body) ~= "table" or type(body.items) ~= "table" then
			return json({ error = "expected { items = [...], dry = bool }" }, 400)
		end
		local result = pull.run(project, current, body.items, body.dry == true)
		if not body.dry then
			local count = 0
			for key, file in result.written do
				count += 1
				print(`[xenon] pulled {key} -> {file}`)
			end
			if count > 0 then
				rescan() -- written files show up as changes with studio's hash, so nothing bounces back
			end
		end
		return json(result)
	end

	if path == "/studio" and request.method == "POST" then
		local ok, body = pcall(serde.decode, "json", request.body)
		if not ok or type(body) ~= "table" or type(body.items) ~= "table" then
			return json({ error = "expected { items = [...] }" }, 400)
		end
		studio_report = {}
		for _, item in body.items do
			if type(item) == "table" and type(item.key) == "string" and type(item.kind) == "string" then
				table.insert(studio_report, { key = item.key, kind = item.kind, at = type(item.at) == "number" and item.at or nil })
			end
		end
		return json({ ok = true })
	end

	if path == "/team" and request.method == "POST" then
		local ok, body = pcall(serde.decode, "json", request.body)
		if not ok or type(body) ~= "table" or type(body.place) ~= "number" then
			return json({ error = "expected { place = id, ... }" }, 400)
		end
		team_state = team_state or team.load(project)
		if body.open then
			team.open(project, team_state, body.place)
			return json({ base = team_state.base })
		end
		if team_state.place ~= body.place then
			return json({ error = "open this place first" }, 409)
		end
		for key, value in body.base or {} do
			team_state.base[key] = value or nil
		end
		for _, item in body.backup or {} do
			local file = team.backup(project, `{project.base_dir}/studio/{item.key}.luau`, item.source)
			print(`[xenon] team: Studio's version of {item.key} kept in {file}`)
		end
		local result = { written = {}, trashed = {}, refused = {} }
		if body.trash or body.write then
			rescan() -- what the plugin planned against is checked with the files as they are now
			local before = current
			result = team.run(project, current, body, team_state)
			for key, file in result.trashed do
				print(`[xenon] team: {key} was deleted in Studio, file moved to {file}`)
				record("remove", before[key]) -- known on purpose, no grace time
				current[key] = nil
			end
			for key, file in result.written do
				print(`[xenon] team: {key} -> {file}`)
			end
			rescan()
			for key in result.written do
				team_state.wrote[key] = current[key] and current[key].hash
			end
		end
		team.save(project, team_state)
		return json(result)
	end

	if path == "/changes" then
		local since = tonumber(request.query and request.query.since) or 0
		local oldest = log[1] and log[1].version or version + 1
		-- since > version: the plugin knew a newer server run, this one restarted
		if since > version or (since < oldest - 1 and since < version) then
			return json({ version = version, session = session, resync = true, changes = {} })
		end
		local changes = {}
		for _, item in log do
			if item.version > since then
				table.insert(changes, { version = item.version, kind = item.kind, entry = public(item.entry, item.kind ~= "remove") })
			end
		end
		return json({ version = version, session = session, changes = changes })
	end

	return json({ error = "not found" }, 404)
end


-- MAIN -------------------------

local server = {}

-- loads the project and does the first scan. a fresh run: new session, version 0, empty log.
-- tests call init / rescan / handle directly, without the http server
function server.init(project_file: string)
	project = mapping.load_project(project_file)
	cache = {}
	version = 0
	log = {}
	missing = {}
	plugin_state = nil
	studio_report = {}
	team_state = nil
	locked_cache = {}
	session = tostring(os.time()) .. "-" .. tostring(math.random(100000, 999999))
	current = index(mapping.snapshot(project, cache))
end

server.rescan = rescan
server.handle = handle
server.plugin_timeout = plugin_timeout

-- blocks forever: initial scan, http server, rescan loop
function server.start(project_file: string, port: number)
	server.init(project_file)

	local count = 0
	for _, entry in current do
		if not entry.folder then
			count += 1
		end
	end

	local served, serve_error = pcall(net.serve, port, function(request)
		local ok, response = pcall(handle, request)
		if ok then
			return response
		end
		warn("[xenon] request failed: " .. tostring(response))
		return json({ error = tostring(response) }, 500)
	end)
	if not served then
		local message = tostring(serve_error)
		if message:find("10048", 1, true) or message:lower():find("address already in use", 1, true) then
			print(`[xenon] port {port} is already in use: another xenon serve is probably still running (another terminal, or a game folder you synced before).`)
			print(`[xenon] see which: xenon status --port {port}`)
			print(`[xenon] stop that one (Ctrl+C in its terminal), or use another port: xenon serve --port {port + 1}  (and set the same port in the plugin's settings)`)
		else
			print(`[xenon] can't start the server on port {port}: {message}`)
		end
		process.exit(1)
	end

	print(`[xenon] serving "{project.name}" on http://localhost:{port}  ({count} scripts)`)
	print("[xenon] studio: Plugins tab -> Xenon -> Connect.  stop: Ctrl+C")

	while true do
		task.wait(POLL_SECONDS)
		local ok, err = pcall(rescan)
		if not ok then
			warn("[xenon] rescan failed: " .. tostring(err))
		end
	end
end

return server
