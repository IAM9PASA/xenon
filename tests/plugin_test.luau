-- run: lune run tests/plugin_test.luau   (from the xenon folder)
-- the whole plugin script (ui, buttons, poll loop) against a small fake studio and the real server.
-- the fake has just enough of Instance for the plugin; layout and looks are not checked.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local task = require("@lune/task")

local assets = require("../src/assets")
local server = require("../src/server")
assets.version = "1.2.0" -- what xenon.luau sets

local ROOT = "tests/_plugin_fixture"
if fs.isDir(ROOT) then
	fs.removeDir(ROOT)
end

local failures, checks = 0, 0
local function check(label, ok)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL", label)
	end
end

-- FAKE STUDIO -------------------------

local function signal()
	local list = {}
	return {
		Connect = function(_, fn)
			list[fn] = true
			return {
				Disconnect = function()
					list[fn] = nil
				end,
			}
		end,
		Fire = function(_, ...)
			for fn in table.clone(list) do
				task.spawn(fn, ...)
			end
		end,
	}
end

local PARENTS = { Script = "BaseScript", LocalScript = "BaseScript", BaseScript = "LuaSourceContainer", ModuleScript = "LuaSourceContainer", Frame = "GuiObject", TextLabel = "GuiObject", TextButton = "GuiObject", ScrollingFrame = "GuiObject", TextBox = "GuiObject" }
local SIGNALS = { MouseButton1Click = true, MouseEnter = true, MouseLeave = true, FocusLost = true, DescendantAdded = true, Click = true }

local methods = {}
local raw = {} -- instance -> its fields
local meta = {}
local function new(class: string)
	local inst = setmetatable({}, meta)
	raw[inst] = { ClassName = class, Name = class, children = {}, attributes = {} }
	if PARENTS[class] == "BaseScript" then
		raw[inst].Enabled = true
		raw[inst].RunContext = { Name = "Legacy" }
	end
	if PARENTS[class] == "LuaSourceContainer" or PARENTS[class] == "BaseScript" then
		raw[inst].Source = ""
	end
	return inst
end
function meta.__index(self, key)
	local fields = raw[self]
	if methods[key] then
		return methods[key]
	elseif SIGNALS[key] and not fields[key] then
		fields[key] = signal()
	end
	return fields[key]
end
function meta.__newindex(self, key, value)
	local fields = raw[self]
	if key ~= "Parent" then
		fields[key] = value
		return
	end
	if fields.Parent then
		local list = raw[fields.Parent].children
		table.remove(list, table.find(list, self))
	end
	fields.Parent = value
	if value then
		table.insert(raw[value].children, self)
		local added = methods.GetDescendants(self)
		table.insert(added, self)
		local node = value
		while node do
			for _, inst in added do
				if raw[node].DescendantAdded then
					raw[node].DescendantAdded:Fire(inst)
				end
			end
			node = raw[node].Parent
		end
	end
end
function methods.GetChildren(self)
	return table.clone(raw[self].children)
end
function methods.GetDescendants(self)
	local out = {}
	for _, child in raw[self].children do
		table.insert(out, child)
		table.move(methods.GetDescendants(child), 1, #methods.GetDescendants(child), #out + 1, out)
	end
	return out
end
function methods.FindFirstChild(self, name)
	for _, child in raw[self].children do
		if raw[child].Name == name then
			return child
		end
	end
	return nil
end
function methods.IsA(self, class)
	local at = raw[self].ClassName
	while at do
		if at == class then
			return true
		end
		at = PARENTS[at]
	end
	return false
end
function methods.IsDescendantOf(self, other)
	local node = raw[self].Parent
	while node and node ~= other do
		node = raw[node].Parent
	end
	return node ~= nil
end
function methods.GetFullName(self)
	return raw[self].Name
end
function methods.Destroy(self)
	self.Parent = nil
end
function methods.GetAttributes(self)
	return table.clone(raw[self].attributes)
end
function methods.GetAttribute(self, name)
	return raw[self].attributes[name]
end
function methods.SetAttribute(self, name, value)
	raw[self].attributes[name] = value
end
function methods.GetTags()
	return {}
end

local game = new("DataModel")
raw[game].PlaceId = 77
local server_up = true
local recordings = 0
local services = {
	HttpService = {
		JSONEncode = function(_, data)
			return serde.encode("json", data)
		end,
		JSONDecode = function(_, text)
			return serde.decode("json", text)
		end,
		RequestAsync = function(_, options)
			assert(server_up, "connection refused")
			local path, query_text = options.Url:match("^http://localhost:%d+([^?]*)%??(.*)$")
			local query = {}
			for k, v in query_text:gmatch("([^&=]+)=([^&]*)") do
				query[k] = v
			end
			local response = server.handle({ method = options.Method, path = path, query = query, body = options.Body or "" })
			return { Success = response.status == 200, StatusCode = response.status, StatusMessage = "", Body = response.body }
		end,
	},
	ChangeHistoryService = {
		TryBeginRecording = function()
			recordings += 1
			return "id"
		end,
		FinishRecording = function() end,
	},
	ScriptEditorService = {
		GetEditorSource = function(_, inst)
			return inst.Source
		end,
		UpdateSourceAsync = function(_, inst, fn)
			local source = fn(inst.Source)
			if source ~= nil then
				inst.Source = source
			end
		end,
	},
	AssetService = {},
	InsertService = {},
	CollectionService = {},
}
function methods.GetService(self, name)
	if services[name] then
		return services[name]
	end
	local found = methods.FindFirstChild(self, name)
	if not found then
		found = new(name)
		found.Name = name
		found.Parent = game
	end
	return found
end

-- any Enum.X.Y, and value types the ui only passes around
local function any(name)
	return setmetatable({ Name = name }, {
		__index = function(_, key)
			return any(key)
		end,
	})
end
local value_type = setmetatable({}, {
	__index = function()
		return function(...)
			return { ... }
		end
	end,
})

local buttons = {} -- every TextButton the plugin made
local saved = {}
local toolbar_button = new("ToolbarButton")
local unloading = signal()
local plugin = {
	CreateToolbar = function()
		return {
			CreateButton = function()
				return toolbar_button
			end,
		}
	end,
	CreateDockWidgetPluginGui = function()
		return new("Widget")
	end,
	GetSetting = function()
		return saved
	end,
	SetSetting = function(_, _, value)
		saved = value
	end,
	Unloading = unloading,
}

local warnings = {}
local function load_file(path: string, extra)
	local env = {
		game = game,
		plugin = plugin,
		task = task,
		Enum = any("Enum"),
		Color3 = value_type,
		UDim = value_type,
		UDim2 = value_type,
		Vector2 = value_type,
		Vector3 = value_type,
		CFrame = value_type,
		Content = value_type,
		DockWidgetPluginGuiInfo = value_type,
		Instance = {
			new = function(class)
				local inst = new(class)
				if class == "TextButton" then
					table.insert(buttons, inst)
				end
				return inst
			end,
		},
		print = function() end,
		warn = function(text)
			table.insert(warnings, text)
		end,
	}
	for key, value in extra or {} do
		env[key] = value
	end
	return luau.load(fs.readFile(path), { debugName = path, environment = env })
end

local function start_plugin(headless_port: number?)
	load_file("plugin/xenon_plugin.luau", {
		script = { checksum = "src/checksum.luau", diff = "src/diff.luau", tree = "plugin/tree.luau", team = "plugin/team.luau",
			GetAttribute = function(_, name)
				if name == "version" then
					return "1.2.0"
				end
				return name == "headless_port" and headless_port or nil
			end,
		},
		require = function(path)
			return load_file(path)()
		end,
	})()
end

local function in_ui(inst): boolean
	while inst do
		if inst.Visible == false then
			return false
		elseif inst.ClassName == "Widget" then
			return true
		end
		inst = inst.Parent
	end
	return false
end

-- clicks the visible button with this text (rows: the text of a label inside)
local function click(text: string): boolean
	for _, b in buttons do
		if in_ui(b) then
			local hit = b.Text == text
			for _, child in b:GetChildren() do
				hit = hit or child.Text == text
			end
			if hit then
				b.MouseButton1Click:Fire()
				task.wait(0.05)
				return true
			end
		end
	end
	return false
end

local function shows(text: string): boolean
	local function walk(inst)
		if inst.Visible == false then
			return false
		end
		if type(inst.Text) == "string" and inst.Text:find(text, 1, true) then
			return true
		end
		for _, child in inst:GetChildren() do
			if walk(child) then
				return true
			end
		end
		return false
	end
	for _, b in buttons do
		local node = b
		while node and node.ClassName ~= "Widget" do
			node = node.Parent
		end
		if node then
			return walk(node)
		end
	end
	return false
end

local function wait_for(fn): boolean
	for _ = 1, 120 do
		server.rescan()
		if fn() then
			return true
		end
		task.wait(0.1)
	end
	return false
end

-- PROJECT -------------------------

local function write(path: string, text: string)
	fs.writeDir(ROOT .. "/" .. (path:match("^(.*)/") or ""))
	fs.writeFile(ROOT .. "/" .. path, text)
end
local function read(path: string): string?
	return fs.isFile(ROOT .. "/" .. path) and fs.readFile(ROOT .. "/" .. path) or nil
end
write("default.project.json", '{"name":"fake","tree":{"$className":"DataModel","ServerScriptService":{"$path":"src"}}}')
write("src/main.server.luau", "print('disk')")

local sss = game:GetService("ServerScriptService")
local function script_in(parent, class, name, source)
	local inst = new(class)
	inst.Name = name
	inst.Source = source
	inst.Parent = parent
	return inst
end

-- 1. the normal mode still works through the same ui -------------------------

server.init(ROOT .. "/default.project.json")
saved = { poll_seconds = 0.1, icon_decal = 0 }
start_plugin()
check("starts not connected", shows("Not connected"))
click("Connect")
check("normal: asks on connect", wait_for(function()
	return shows("1 change ready")
end))
check("normal: apply", click("Apply") and sss:FindFirstChild("main").Source == "print('disk')")
write("src/util.luau", "return 1")
check("normal: live file", wait_for(function()
	return sss:FindFirstChild("util") ~= nil
end))
check("normal: pull button", shows("Pull from Studio"))

-- 1b. edits in studio are found without touching the file, conflicts end by themselves
local function studio_info()
	return serde.decode("json", server.handle({ method = "GET", path = "/info", query = {}, body = "" }).body).plugin
end
local function only_in_studio(key: string, kind: string)
	for _, item in studio_info().studio_only_changes or {} do
		if item.key == key and item.kind == kind then
			return item
		end
	end
	return nil
end
local UTIL = "ServerScriptService/util"
check("drift: nothing at first", wait_for(function()
	return studio_info().in_sync
end) and #studio_info().studio_only_changes == 0 and #studio_info().conflict_files == 0)
task.wait(2.2) -- one look at studio has passed: from here on the time of an edit is known
sss:FindFirstChild("util").Source = "return 'studio'"
check("drift: a studio edit is reported, file untouched", wait_for(function()
	return only_in_studio(UTIL, "edited") ~= nil
end))
local edit = only_in_studio(UTIL, "edited")
check("drift: file name and both times", edit and edit.file == "src/util.luau" and edit.disk_changed_at ~= nil and edit.studio_changed_at ~= nil)
check("drift: shown in the plugin", shows("1 only in Studio") and shows("EDITED"))
check("drift: does not hold up --wait", studio_info().in_sync == true)
script_in(sss, "ModuleScript", "fresh", "return 'no file'")
local holder = new("Model")
holder.Name = "car"
holder.Parent = sss
script_in(holder, "ModuleScript", "inside", "return 1")
check("drift: a script without a file", wait_for(function()
	return only_in_studio("ServerScriptService/fresh", "new") ~= nil
end))
check("drift: a script inside a model is not listed", only_in_studio("ServerScriptService/car/inside", "new") == nil)
sss:FindFirstChild("fresh").Parent = nil
holder.Parent = nil

write("src/util.luau", "return 'disk'")
check("drift: now the file changed too: a conflict with a name", wait_for(function()
	local info = studio_info()
	return info.conflicts == 1 and #info.conflict_files == 1 and info.conflict_files[1].file == "src/util.luau"
end))
check("drift: conflict has both times, nothing overwritten", studio_info().conflict_files[1].studio_changed_at ~= nil and studio_info().conflict_files[1].disk_changed_at ~= nil and sss:FindFirstChild("util").Source == "return 'studio'" and read("src/util.luau") == "return 'disk'")
-- made equal by hand in studio. the file does not change, line endings don't count
write("src/util.luau", "return {\r\n}\r\n")
task.wait(1)
sss:FindFirstChild("util").Source = "return {\n}\n"
check("drift: same code ends the conflict", wait_for(function()
	local info = studio_info()
	return info.conflicts == 0 and #info.conflict_files == 0 and info.in_sync and shows("In sync")
end))
-- conflict, then the studio edit is undone: the file comes in
sss:FindFirstChild("util").Source = "return 'again'"
write("src/util.luau", "return 'newer'")
check("drift: conflict again", wait_for(function()
	return studio_info().conflicts == 1
end))
sss:FindFirstChild("util").Source = "return {\n}\n"
check("drift: studio edit undone, the file comes in", wait_for(function()
	return sss:FindFirstChild("util").Source == "return 'newer'" and studio_info().in_sync
end))
-- xenon serve restarts while studio has an edit, Auto on: the edit must survive
sss:FindFirstChild("util").Source = "return 'kept'"
click("Auto  OFF")
server.init(ROOT .. "/default.project.json")
check("drift: server restart reports it again", wait_for(function()
	return only_in_studio(UTIL, "edited") ~= nil
end))
check("drift: server restart with Auto on keeps the studio edit", sss:FindFirstChild("util").Source == "return 'kept'")
click("Auto  ON")
click("Pull from Studio")
check("drift: pull offers it", wait_for(function()
	return shows("1 script to write to disk")
end))
click("Write to disk")
check("drift: pulled, nothing left", wait_for(function()
	return read("src/util.luau") == "return 'kept'" and #studio_info().studio_only_changes == 0
end))
write("src/util.luau", "return 1")
wait_for(function()
	return sss:FindFirstChild("util").Source == "return 1"
end)

-- 2. team mode -------------------------

click("Settings")
check("team toggle is on the settings page", shows("Team mode (two-way sync)"))
for _, b in buttons do
	local label = b.Parent and b.Parent:GetChildren()
	for _, child in label or {} do
		if child.Text == "Team mode (two-way sync)" and in_ui(b) then
			b.MouseButton1Click:Fire()
		end
	end
end
task.wait(0.05)
check("switching the mode disconnects", saved.team_mode == true and shows("Team mode is on now"))

sss:FindFirstChild("main").Source = "print('place')"
click("Connect")
check("team: first connect asks", wait_for(function()
	return shows("1 change ready") and shows("TO DISK")
end))
check("team: file not touched yet", read("src/main.server.luau") == "print('disk')")
click("Apply")
check("team: applied", wait_for(function()
	return read("src/main.server.luau") == "print('place')"
end))
check("team: status", wait_for(function()
	return shows("Team sync on")
end))
check("team: no pull button", not shows("Pull from Studio"))

script_in(sss, "ModuleScript", "added", "return 'studio'")
check("team: new studio script becomes a file", wait_for(function()
	return read("src/added.luau") == "return 'studio'"
end))
write("src/added.luau", "return 'edited file'")
check("team: file edit goes to studio", wait_for(function()
	return sss:FindFirstChild("added").Source == "return 'edited file'"
end))
sss:FindFirstChild("util").Parent = nil
check("team: studio delete goes to the trash", wait_for(function()
	return read("src/util.luau") == nil
end))

-- conflict: pick a side in the ui
wait_for(function()
	return shows("Team sync on")
end)
write("src/added.luau", "return 'mine'")
sss:FindFirstChild("added").Source = "return 'theirs'"
check("team: conflict shown", wait_for(function()
	return shows("1 to choose") and shows("CONFLICT")
end))
check("team: conflict has a name", wait_for(function()
	local list = studio_info().conflict_files or {}
	return #list == 1 and list[1].file == "src/added.luau" and list[1].studio_changed_at ~= nil
end))
check("team: conflict touches nothing", read("src/added.luau") == "return 'mine'" and sss:FindFirstChild("added").Source == "return 'theirs'")
check("team: row opens the choice", click("CONFLICT") and shows("Use my file") and shows("edited in Studio and on disk"))
click("Use my file")
check("team: my file wins", wait_for(function()
	return sss:FindFirstChild("added").Source == "return 'mine'" and shows("Team sync on")
end))

-- many deletes: asked, cancel, bring back for everyone
for i = 1, 12 do
	script_in(sss, "ModuleScript", "m" .. i, "return " .. i)
end
check("team: 12 new files", wait_for(function()
	return read("src/m12.luau") ~= nil and read("src/m1.luau") ~= nil
end))
for i = 1, 12 do
	sss:FindFirstChild("m" .. i).Parent = nil
end
check("team: many deletes ask", wait_for(function()
	return shows("12 scripts deleted in Studio")
end))
check("team: files still there", read("src/m1.luau") ~= nil)
click("Cancel")
check("team: cancel gives choices", wait_for(function()
	return shows("12 to choose")
end))
click("CONFLICT")
check("team: choose for all", click("☐  Do the same for all 12 conflicts") and shows("☑"))
click("Use my file")
check("team: all back in studio", wait_for(function()
	return sss:FindFirstChild("m1") ~= nil and sss:FindFirstChild("m12") ~= nil
end))

-- server gone and back
server_up = false
check("team: lost server", wait_for(function()
	return shows("Lost the server")
end))
sss:FindFirstChild("main").Source = "print('while down')"
server.init(ROOT .. "/default.project.json")
server_up = true
check("team: catches up by itself", wait_for(function()
	return read("src/main.server.luau") == "print('while down')" and shows("Team sync on")
end))
-- what `xenon commit` asks for
local function commit_info()
	return require("@lune/serde").decode("json", server.handle({ method = "GET", path = "/info", query = {}, body = "" }).body)
end
check("team: /info says team mode, nothing on its way", wait_for(function()
	local plugin = commit_info().plugin
	return plugin.team == true and plugin.team_busy == false and plugin.in_sync == true
end))
check("team: /info names the mapped folders", table.find(commit_info().dirs, "src") ~= nil)
click("Disconnect")
check("disconnected", shows("Not connected"))

-- 2b. the version, and a server of another one -------------------------
local function title(): string
	for _, b in buttons do
		local node = b
		while node and node.ClassName ~= "Widget" do
			node = node.Parent
		end
		if node then
			return node.Title
		end
	end
	return ""
end
check("version: in the window title", title() == "Xenon 1.2.0" and shows("Xenon 1.2.0"))
check("version: same as the server, no warning", #warnings == 0)
assets.version = "1.3.0"
click("Connect")
check("version: another server version is named", wait_for(function()
	return title():find("Xenon 1.2.0", 1, true) ~= nil and title():find("server 1.3.0", 1, true) ~= nil
end))
check("version: one warning says what to do", #warnings == 1 and tostring(warnings[1]):find("xenon update", 1, true) ~= nil)
click("Disconnect")
assets.version = nil
click("Connect")
check("version: a server too old to say it", title():find("server older", 1, true) ~= nil)
click("Disconnect")
assets.version = "1.2.0"
click("Connect")
check("version: back to normal", title() == "Xenon 1.2.0")
click("Disconnect")
table.clear(warnings)

for _, text in warnings do
	check("no warning: " .. tostring(text), false)
end
unloading:Fire()

-- 3. headless: connects and applies with nobody clicking -------------------------

table.clear(buttons)
table.clear(warnings)
write("src/main.server.luau", "print('headless')")
server.init(ROOT .. "/default.project.json")
local installed = { port = 1234, team_mode = true, connect_source = "studio" }
saved = installed
server_up = false
start_plugin(34899)
task.wait(2.5)
check("headless: says it waits, once", #warnings == 1 and tostring(warnings[1]):find("34899", 1, true) ~= nil)
server_up = true
check("headless: connects and applies by itself", wait_for(function()
	return sss:FindFirstChild("main").Source == "print('headless')"
end))
write("src/later.luau", "return 1")
check("headless: live file", wait_for(function()
	return sss:FindFirstChild("later") ~= nil
end))
check("headless: ignores the saved settings", shows("Auto  ON") and read("src/main.server.luau") == "print('headless')")
click("Auto  ON")
check("headless: never saves settings", saved == installed)
unloading:Fire()
fs.removeDir(ROOT)
if failures > 0 then
	error(`{failures} of {checks} plugin checks failed`)
end
print(`all {checks} plugin tests passed`)
require("@lune/process").exit(0) -- the plugin's idle loop would keep lune running
