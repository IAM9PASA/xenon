-- team mode, server side: the shared place -> this machine's files (see plugin/team.luau).
-- unlike pull it may also move a file to the trash, turn Name.luau into Name/init.luau and edit .meta.json.
-- nothing is ever deleted for good: removed files, and files with work that only existed on this disk,
-- go to <project>/.xenon/trash/<date>/<same path>.
--
--   team.load(project) / team.open(project, state, place) / team.save(project, state)
--   team.run(project, current, body, state) -> { written, trashed, refused }   key -> file / file / reason
--     body.trash = { key, expect }                 expect: hash the plugin planned against
--     body.write = pull item + { expect?, sig, run_context? }
--   a key in none of the three: the file changed meanwhile, the plugin plans it again

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local datetime = require("@lune/datetime")

local pull = require("./pull")

local FOLDER = ".xenon"
local SUFFIXES = { ".server.luau", ".server.lua", ".client.luau", ".client.lua", ".luau", ".lua" }

local team = {}

local function split_file(file: string): (string, string, string)
	local dir, name = file:match("^(.*)[/\\]([^/\\]+)$")
	for _, suffix in SUFFIXES do
		if name:sub(-#suffix) == suffix then
			return dir, name:sub(1, -#suffix - 1), suffix
		end
	end
	return dir, name, ""
end

-- STATE -------------------------

local function own_folder(project): string
	local folder = `{project.base_dir}/{FOLDER}`
	if not fs.isDir(folder) then
		fs.writeDir(folder)
	end
	if not fs.isFile(folder .. "/.gitignore") then
		fs.writeFile(folder .. "/.gitignore", "*\n") -- this machine only, never committed
	end
	return folder
end

-- { place, base = { key -> sig }, wrote = { key -> hash } }. wrote: what team mode last wrote to that file
function team.load(project)
	local file = `{project.base_dir}/{FOLDER}/team.json`
	if fs.isFile(file) then
		local ok, data = pcall(serde.decode, "json", fs.readFile(file))
		if ok and type(data) == "table" and type(data.base) == "table" and type(data.wrote) == "table" then
			return data
		end
		warn(`[xenon] {file} is not readable, starting over (the plugin will ask before it writes)`)
	end
	return { place = 0, base = {}, wrote = {} }
end

function team.save(project, state)
	fs.writeFile(own_folder(project) .. "/team.json", serde.encode("json", state))
end

-- another place (or an unpublished one, which has no id): what we knew does not count
function team.open(project, state, place: number)
	if place == 0 or state.place ~= place then
		state.place = place
		state.base = {}
		team.save(project, state)
	end
end

-- TRASH -------------------------

-- a free path in today's trash for this file, folders made
local function trash_path(project, file: string): string
	local inside = file:sub(#project.base_dir + 2):gsub("%.%.", "_")
	local stamp = datetime.now():formatLocalTime("%Y-%m-%d_%H-%M-%S")
	local base = `{own_folder(project)}/trash/{stamp}`
	local target = `{base}/{inside}`
	local n = 1
	while fs.isFile(target) do
		n += 1
		target = `{base}-{n}/{inside}`
	end
	fs.writeDir((target:match("^(.*)[/\\]")))
	return target
end

function team.backup(project, file: string, contents: string): string
	local target = trash_path(project, file)
	fs.writeFile(target, contents)
	return target
end

local function trash_file(project, file: string): string
	local target = trash_path(project, file)
	fs.move(file, target)
	return target
end

-- empty folders above a trashed file go too (git doesn't keep them). mapped roots stay
local function clean_up(project, dir: string)
	local roots = {}
	for _, root in project.roots do
		roots[root.dir] = true
	end
	while #dir > #project.base_dir and not roots[dir] and fs.isDir(dir) and #fs.readDir(dir) == 0 do
		fs.removeDir(dir)
		dir = dir:match("^(.*)[/\\]")
	end
end

-- META -------------------------

local function meta_file(file: string): string
	local dir, name = split_file(file)
	return `{dir}/{name}.meta.json`
end

-- Disabled / RunContext live in the .meta.json next to the script, other properties are kept
local function write_meta(file: string, class: string, disabled: boolean?, run_context: string?): string?
	if class == "ModuleScript" then
		return nil
	end
	local path = meta_file(file)
	local meta = {}
	if fs.isFile(path) then
		local ok, data = pcall(serde.decode, "json", fs.readFile(path))
		if not ok or type(data) ~= "table" then
			return "its .meta.json is not valid json"
		end
		meta = data
	end
	local props = meta.properties or {}
	local was_disabled = props.Disabled == true or props.Enabled == false
	local context = run_context or "Legacy"
	if was_disabled == (disabled == true) and (props.RunContext or "Legacy") == context then
		return nil
	end
	props.Enabled = nil
	props.Disabled = disabled and true or nil
	props.RunContext = context ~= "Legacy" and context or nil
	meta.properties = next(props) and props or nil
	if next(meta) then
		fs.writeFile(path, serde.encode("json", meta, true) .. "\n")
	elseif fs.isFile(path) then
		fs.removeFile(path) -- held nothing but the property that is back to normal
	end
	return nil
end

-- RUN -------------------------

-- may team mode touch this entry's file? reason when not
function team.locked(project, entry): string?
	if entry.data then
		return "comes from a .json / .toml file"
	end
	for _, root in project.roots do
		if root.dir == entry.file then
			return "the project file points straight at it"
		end
	end
	local ok, reason = pull.writable_dir(project, (entry.file:match("^(.*)[/\\]")))
	return if ok then nil else reason
end

-- Name.luau -> Name/init.luau, so child scripts have a place
local function make_folder(project, entry): string?
	local reason = team.locked(project, entry)
	if reason then
		return reason
	end
	local dir, name, suffix = split_file(entry.file)
	local folder = `{dir}/{name}`
	if fs.isDir(folder) or fs.isFile(folder) then
		return `"{name}" already exists next to {name}{suffix}`
	end
	fs.writeDir(folder)
	fs.move(entry.file, `{folder}/init{suffix}`)
	if fs.isFile(`{dir}/{name}.meta.json`) then
		fs.move(`{dir}/{name}.meta.json`, `{folder}/init.meta.json`)
	end
	entry.file = `{folder}/init{suffix}`
	entry.dir = folder
	return nil
end

local INIT = { Script = "init.server.luau", LocalScript = "init.client.luau", ModuleScript = "init.luau" }

-- `current` must be fresh (the server rescans right before)
function team.run(project, current, body, state)
	local written, trashed, refused = {}, {}, {}
	current = table.clone(current)

	for _, item in body.trash or {} do
		local entry = current[item.key]
		if not entry or entry.folder or entry.model or entry.hash ~= item.expect then
			continue
		end
		local reason = team.locked(project, entry)
		if reason then
			refused[item.key] = reason
			continue
		end
		local meta = meta_file(entry.file)
		trashed[item.key] = trash_file(project, entry.file)
		if fs.isFile(meta) then
			trash_file(project, meta)
		end
		clean_up(project, (entry.file:match("^(.*)[/\\]")))
		state.base[item.key], state.wrote[item.key] = nil, nil
		current[item.key] = if entry.dir and fs.isDir(entry.dir)
			then { key = item.key, path = entry.path, class = "Folder", folder = true, dir = entry.dir }
			else nil
	end

	local writes = table.clone(body.write or {})
	table.sort(writes, function(a, b)
		return #a.path < #b.path
	end)
	local queue, by_key = {}, {}
	for _, item in writes do
		local key = item.key
		local entry = current[key]
		local script_entry = entry and not entry.folder and not entry.model
		if (script_entry and entry.hash or nil) ~= item.expect then
			continue
		end
		if not INIT[item.class] or type(item.source) ~= "string" then
			refused[key] = "not a script"
			continue
		end

		if script_entry then
			local reason = team.locked(project, entry)
			if reason then
				refused[key] = reason
				continue
			end
			if entry.class ~= item.class then
				-- Name.luau became Name.server.luau
				trash_file(project, entry.file)
				entry = if entry.dir then { key = key, path = entry.path, class = "Folder", folder = true, dir = entry.dir } else nil
				current[key] = entry
			elseif state.wrote[key] ~= entry.hash and entry.hash ~= item.hash then
				team.backup(project, entry.file, fs.readFile(entry.file)) -- written on this machine, keep a copy
			end
		end

		if entry and entry.folder then
			-- a folder on disk that is a script in studio
			local ok, reason = false, "its folder is not on disk"
			if entry.dir then
				ok, reason = pull.writable_dir(project, entry.dir)
			end
			if not ok then
				refused[key] = reason
				continue
			end
			local file = `{entry.dir}/{INIT[item.class]}`
			pull.write_source(file, item.source)
			written[key] = file
			current[key] = { key = key, path = item.path, class = item.class, file = file, dir = entry.dir }
			by_key[key] = item
			continue
		end

		local parent = #item.path > 1 and current[table.concat(item.path, "/", 1, #item.path - 1)]
		if not entry and parent and not parent.folder and not parent.model and not parent.dir then
			parent = table.clone(parent)
			local reason = make_folder(project, parent)
			if reason then
				refused[key] = reason
				continue
			end
			current[parent.key] = parent
		end
		table.insert(queue, item)
		by_key[key] = item
	end

	local result = pull.run(project, current, queue, false)
	for key, file in result.written do
		written[key] = file
	end
	for key, reason in result.refused do
		refused[key] = reason
	end
	for key, file in written do
		local item = by_key[key]
		local problem = write_meta(file, item.class, item.disabled, item.run_context)
		if problem then
			warn(`[xenon] {key}: {problem}`)
		end
		state.base[key] = item.sig
	end
	return { written = written, trashed = trashed, refused = refused }
end

return team
