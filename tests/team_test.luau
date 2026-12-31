-- run: lune run tests/team_test.luau   (from the xenon folder)
-- team mode end to end: three machines (own folder, own server, own plugin/team.luau) and ONE shared
-- lune DataModel, like three studios in one team create place. time is simulated.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local luau = require("@lune/luau")
local checksum = require("../src/checksum")
local make_tree = require("../plugin/tree")
local make_team = require("../plugin/team")

-- src/server keeps one project in its locals: a fresh copy of the module per machine
local modules = {
	["@lune/net"] = require("@lune/net"),
	["@lune/serde"] = serde,
	["@lune/task"] = require("@lune/task"),
	["@lune/process"] = require("@lune/process"),
	["@lune/datetime"] = require("@lune/datetime"),
	["./assets"] = require("../src/assets"),
	["./mapping"] = require("../src/mapping"),
	["./pull"] = require("../src/pull"),
	["./team"] = require("../src/team"),
}
local function new_server()
	return luau.load(fs.readFile("src/server.luau"), {
		debugName = "server",
		environment = {
			require = function(name)
				return modules[name]
			end,
			print = function() end,
		},
	})()
end

local ROOT = "tests/_team_fixture"
local S = "ServerScriptService"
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

local game -- the shared place
local now = 0

local function find(path: string)
	local node = game:GetService(path:match("^[^/]+"))
	for name in path:gmatch("/([^/]+)") do
		node = node and node:FindFirstChild(name)
	end
	return node
end

local function studio(path: string, class: string, source: string?)
	local parent = find((path:match("^(.*)/")))
	local inst = roblox.Instance.new(class)
	inst.Name = path:match("[^/]+$")
	if source then
		inst.Source = source
	end
	inst.Parent = parent
	return inst
end

local LIMITS = { changes = 20, deletes = 10, auto_accept = false, auto_apply = true }

-- MACHINE -------------------------

local Machine = {}
Machine.__index = Machine

local function machine(name: string, place: number?)
	local self = setmetatable({ dir = `{ROOT}/{name}`, place = place or 1, version = 0, offline = false, name = name }, Machine)
	fs.writeDir(self.dir)
	fs.writeFile(self.dir .. "/default.project.json", serde.encode("json", {
		name = "team",
		tree = {
			["$className"] = "DataModel",
			ServerScriptService = { ["$path"] = "src/server" },
			ReplicatedStorage = { ["$path"] = "src/shared", Packages = { ["$path"] = "Packages" } },
		},
	}))
	fs.writeDir(self.dir .. "/src/server")
	fs.writeDir(self.dir .. "/src/shared")
	return self
end

function Machine:write(path: string, text: string)
	local full = `{self.dir}/{path}`
	fs.writeDir((full:match("^(.*)/")))
	fs.writeFile(full, text)
end

function Machine:read(path: string): string?
	local full = `{self.dir}/{path}`
	return fs.isFile(full) and fs.readFile(full) or nil
end

function Machine:delete(path: string)
	local full = `{self.dir}/{path}`
	if fs.isDir(full) then
		fs.removeDir(full)
	else
		fs.removeFile(full)
	end
end

function Machine:trash(): { string }
	local out = {}
	local function walk(dir)
		for _, name in fs.isDir(dir) and fs.readDir(dir) or {} do
			if fs.isDir(dir .. "/" .. name) then
				walk(dir .. "/" .. name)
			else
				table.insert(out, dir .. "/" .. name)
			end
		end
	end
	walk(self.dir .. "/.xenon/trash")
	return out
end

function Machine:trash_has(text: string): boolean
	for _, file in self:trash() do
		if fs.readFile(file) == text then
			return true
		end
	end
	return false
end

-- the server module holds one project: each machine gets its own copy of the module state
function Machine:request(method, path, body)
	if self.offline then
		return nil, "offline"
	end
	local query = {}
	for k, v in path:gmatch("[?&]([^=]+)=([^&]+)") do
		query[k] = v
	end
	local response = self.server.handle({ method = method, path = path:match("^[^?]+"), query = query, body = body and serde.encode("json", body) or "" })
	if (response.status or 200) >= 300 then
		return nil, response.body
	end
	return serde.decode("json", response.body)
end

function Machine:connect()
	self.server = new_server()
	self.server.init(self.dir .. "/default.project.json")
	local tree = make_tree({ root = game, Instance = roblox.Instance, checksum = checksum })
	local team
	team = make_team({
		root = game,
		tree = tree,
		checksum = checksum,
		scripts = function()
			local out = {}
			for _, name in { "ServerScriptService", "ReplicatedStorage" } do
				for _, inst in game:GetService(name):GetDescendants() do
					if inst:IsA("LuaSourceContainer") then
						table.insert(out, inst)
					end
				end
			end
			return out
		end,
		read = function(inst)
			if inst.ClassName == "ModuleScript" then
				return inst.Source, nil, nil
			end
			return inst.Source, inst.Disabled, inst.RunContext.Name
		end,
		write = function(inst, old_hash, source)
			if self.before_write then
				self.before_write(inst)
			end
			if old_hash and checksum(inst.Source) ~= old_hash then
				return false
			end
			inst.Source = source
			return true
		end,
		set_props = function(inst, disabled, context)
			if inst.ClassName ~= "ModuleScript" then
				inst.Disabled = disabled == true
				inst.RunContext = roblox.Enum.RunContext[context]
			end
		end,
		record = function(fn)
			fn()
		end,
		request = function(method, path, body)
			return self:request(method, path, body)
		end,
		build_model = function(entry)
			tree.ensure(entry.path, entry.class)
		end,
	})
	self.team = team
	self.sync = team.new(self.place)
	assert(self.sync:open())
	return self:tick()
end

function Machine:poll()
	local result = self:request("GET", `/changes?since={self.sync.version}`)
	self.sync:changes(result.changes)
	self.sync.version = result.version
end

-- one poll of the plugin. returns the plan, and whether it waits for the user
function Machine:tick(approve)
	self.server.rescan()
	self:poll()
	self.sync:scan(now)
	local plan = self.sync:plan(now)
	local asks = not approve and self.sync:needs_review(plan, LIMITS)
	if approve then
		self.team.limit(plan, approve)
	end
	if not asks then
		local ok, err, counts = self.sync:run(plan)
		assert(ok, err)
		self.counts = counts
	end
	self.asks = asks
	self.plan_now = plan
	return plan, asks
end

local all = {}
-- everyone polls every second for `seconds`
local function run(seconds: number)
	for _ = 1, seconds do
		now += 1
		for _, m in all do
			m:tick()
		end
	end
end

local function same_everywhere(label: string, path: string, text: string?)
	for _, m in all do
		check(`{label}: {m.name} {path}`, m:read(path) == text)
	end
end

local function quiet(label: string)
	run(6) -- removed folders are reported a few seconds later
	local before = {}
	for i, m in all do
		before[i] = m.server.handle({ method = "GET", path = "/info" }).body
	end
	run(8)
	for i, m in all do
		check(`{label}: {m.name} is quiet`, #m.plan_now.conflicts == 0 and m.team.count(m.plan_now) == 0 and m.server.handle({ method = "GET", path = "/info" }).body == before[i])
	end
end

local function reset()
	game = roblox.Instance.new("DataModel")
	game:GetService("ServerScriptService")
	game:GetService("ReplicatedStorage")
	all = {}
	fs.removeDir(ROOT)
end
fs.writeDir(ROOT)

-- 1. FIRST CONNECT: the place is the truth, asked once -------------------------

reset()
local a, b, c = machine("a"), machine("b"), machine("c")
for _, m in { a, b, c } do
	m:write("src/server/main.server.luau", "print('v1')")
	m:write("src/shared/util.luau", "return 1")
end
studio(`{S}/main`, "Script", "print('v2')") -- newer in the place
studio("ReplicatedStorage/util", "ModuleScript", "return 1")
studio("ReplicatedStorage/extra", "ModuleScript", "return 'extra'")
c:write("src/server/stale.luau", "return 'stale'")

for _, m in { a, b, c } do
	local plan, asks = m:connect()
	check(`first connect asks {m.name}`, asks and #plan.to_disk == 2)
	check(`first connect wrote nothing yet {m.name}`, m:read("src/server/main.server.luau") == "print('v1')")
	m:tick(plan)
	check(`old file kept in trash {m.name}`, m:trash_has("print('v1')"))
end
check("stale file is a choice, not pushed", #c.plan_now.conflicts == 1 and find(`{S}/stale`) == nil)
c.sync:choose(c.plan_now.conflicts, "studio")
c:tick()
check("chosen: stale file in trash", c:read("src/server/stale.luau") == nil and c:trash_has("return 'stale'"))
all = { a, b, c }
same_everywhere("first connect", "src/server/main.server.luau", "print('v2')")
same_everywhere("first connect", "src/shared/extra.luau", "return 'extra'")
quiet("after first connect")

-- 2. LIVE: edit, add, delete from both sides -------------------------

a:write("src/server/main.server.luau", "print('from a')")
run(4)
check("disk edit -> studio", find(`{S}/main`).Source == "print('from a')")
same_everywhere("disk edit", "src/server/main.server.luau", "print('from a')")

find("ReplicatedStorage/util").Source = "return 'typed'"
run(1)
check("still typing: not written yet", b:read("src/shared/util.luau") == "return 1")
run(3)
same_everywhere("studio edit", "src/shared/util.luau", "return 'typed'")

b:write("src/server/services/shop.luau", "return 'shop'")
run(5)
same_everywhere("new file", "src/server/services/shop.luau", "return 'shop'")
studio(`{S}/services/bank`, "Script", "print('bank')")
run(4)
same_everywhere("new studio script", "src/server/services/bank.server.luau", "print('bank')")

local before_trash = #b:trash()
a:delete("src/server/services/shop.luau")
run(12)
check("file deleted -> gone in studio", find(`{S}/services/shop`) == nil)
same_everywhere("file deleted", "src/server/services/shop.luau", nil)
check("deleted file is in b's trash", #b:trash() == before_trash + 1 and b:trash_has("return 'shop'"))
find(`{S}/services/bank`).Parent = nil
run(1)
check("gone for a second: file stays", a:read("src/server/services/bank.server.luau") ~= nil)
run(5)
same_everywhere("studio delete", "src/server/services/bank.server.luau", nil)
check("empty folder removed on disk", not fs.isDir(a.dir .. "/src/server/services"))
quiet("after live changes")

-- moved away and back within the grace time (undo)
local util = find("ReplicatedStorage/util")
util.Parent = nil
run(1)
util.Parent = game:GetService("ReplicatedStorage")
run(4)
same_everywhere("undo", "src/shared/util.luau", "return 'typed'")

-- rename in studio = new file + old one in the trash
util.Name = "tools"
run(6)
same_everywhere("rename new", "src/shared/tools.luau", "return 'typed'")
same_everywhere("rename old", "src/shared/util.luau", nil)

-- 3. SCRIPT WITH CHILDREN, CLASS CHANGE, PROPERTIES -------------------------

studio("ReplicatedStorage/tools/inner", "ModuleScript", "return 'inner'")
run(4)
same_everywhere("child added", "src/shared/tools/init.luau", "return 'typed'")
same_everywhere("child added", "src/shared/tools/inner.luau", "return 'inner'")
same_everywhere("child added", "src/shared/tools.luau", nil)
quiet("after child")

a:delete("src/shared/tools/init.luau")
run(12)
check("init file deleted: folder keeps the child", find("ReplicatedStorage/tools").ClassName == "Folder" and find("ReplicatedStorage/tools/inner") ~= nil)
same_everywhere("init deleted", "src/shared/tools/init.luau", nil)
same_everywhere("init deleted", "src/shared/tools/inner.luau", "return 'inner'")

local top = studio(`{S}/combat`, "Script", "print('combat')")
studio(`{S}/combat/hit`, "ModuleScript", "return 'hit'")
run(4)
same_everywhere("new script with child", "src/server/combat/init.server.luau", "print('combat')")
same_everywhere("new script with child", "src/server/combat/hit.luau", "return 'hit'")
top.Disabled = true
run(4)
check("disabled -> meta on every disk", (b:read("src/server/combat/init.meta.json") or ""):find('"Disabled"') ~= nil)
top.Disabled = false
top.RunContext = roblox.Enum.RunContext.Client
run(4)
local meta = b:read("src/server/combat/init.meta.json") or ""
check("enabled again, run context kept", not meta:find('"Disabled"') and meta:find('"Client"') ~= nil)
quiet("after properties")

a:delete("src/server/main.server.luau")
a:write("src/server/main.luau", "return 'module now'")
run(12)
check("class change -> studio", find(`{S}/main`).ClassName == "ModuleScript")
same_everywhere("class change", "src/server/main.luau", "return 'module now'")
same_everywhere("class change", "src/server/main.server.luau", nil)
quiet("after class change")

-- 4. CONFLICTS -------------------------

a:write("src/server/main.luau", "return 'a'")
b:write("src/server/main.luau", "return 'b'")
run(1) -- a is first, b's file was edited too
run(4)
check("both edited: a is in studio", find(`{S}/main`).Source == "return 'a'")
check("both edited: b keeps its file and gets a conflict", b:read("src/server/main.luau") == "return 'b'" and #b.plan_now.conflicts == 1)
check("others follow studio", c:read("src/server/main.luau") == "return 'a'")
b.sync:choose(b.plan_now.conflicts, "disk")
run(5)
same_everywhere("chosen: my file", "src/server/main.luau", "return 'b'")
check("the studio version it replaced is in b's trash", b:trash_has("return 'a'"))

b:write("src/server/main.luau", "return 'b2'")
find(`{S}/main`).Source = "return 's2'"
run(4)
check("disk vs studio edit is a conflict", #b.plan_now.conflicts == 1 and find(`{S}/main`).Source == "return 's2'")
b.sync:choose(b.plan_now.conflicts, "studio")
run(3)
same_everywhere("chosen: studio", "src/server/main.luau", "return 's2'")
check("the file it replaced is in b's trash", b:trash_has("return 'b2'"))

b:write("src/server/main.luau", "return 'edited'")
find(`{S}/main`).Parent = nil
run(6)
check("deleted in studio, edited on disk: conflict, file stays", #b.plan_now.conflicts == 1 and b:read("src/server/main.luau") == "return 'edited'")
b.sync:choose(b.plan_now.conflicts, "disk")
run(5)
same_everywhere("chosen: file comes back", "src/server/main.luau", "return 'edited'")
quiet("after conflicts")

-- studio changes between the plan and the write: nothing is overwritten
a.before_write = function(inst)
	a.before_write = nil
	inst.Source = "return 'sneaked in'"
end
a:write("src/server/main.luau", "return 'late'")
a:tick()
check("compare-and-swap keeps the newer studio text", find(`{S}/main`).Source == "return 'sneaked in'")
run(4)
check("and it is a conflict", #a.plan_now.conflicts == 1)
a.sync:choose(a.plan_now.conflicts, "studio")
run(3)
quiet("after swap")

-- 5. MASS DELETE -------------------------

for i = 1, 14 do
	a:write(`src/shared/items/i{i}.luau`, `return {i}`)
end
run(5)
same_everywhere("14 new files", "src/shared/items/i14.luau", "return 14")
local items = find("ReplicatedStorage/items")
items.Parent = nil
run(6)
for _, m in all do
	check(`mass delete asks {m.name}`, m.asks and #m.plan_now.trash == 14 and m:read("src/shared/items/i1.luau") ~= nil)
end
a.sync:hold(a.plan_now) -- cancelled: rows to choose from
a:tick()
check("cancel -> choices", not a.asks and #a.plan_now.conflicts == 14)
a.sync:choose(a.plan_now.conflicts, "disk")
run(6)
check("one member brings them back for everyone", find("ReplicatedStorage/items/i7") ~= nil and #b.plan_now.trash == 0)
same_everywhere("brought back", "src/shared/items/i7.luau", "return 7")
quiet("after mass delete")

-- 6. AWAY: changes while disconnected -------------------------

all = { a, b }
find("ReplicatedStorage/items/i1").Source = "return 'while c slept'"
find("ReplicatedStorage/items/i2").Parent = nil
run(6)
c:write("src/shared/items/i3.luau", "return 'c offline'")
c:delete("src/shared/items/i4.luau")
c:write("src/shared/items/new.luau", "return 'c new'")
local plan, asks = c:connect()
check("reconnect does not ask for small changes", not asks)
check("reconnect: studio edit arrives", c:read("src/shared/items/i1.luau") == "return 'while c slept'")
check("reconnect: studio delete arrives, not recreated", c:read("src/shared/items/i2.luau") == nil and find("ReplicatedStorage/items/i2") == nil)
check("reconnect: offline edit goes in", find("ReplicatedStorage/items/i3").Source == "return 'c offline'")
check("reconnect: new file goes in", find("ReplicatedStorage/items/new") ~= nil)
check("reconnect: a file missing on disk is asked", #plan.conflicts == 1 and find("ReplicatedStorage/items/i4") ~= nil)
all = { a, b, c }
run(8)
check("still asked later", #c.plan_now.conflicts == 1 and find("ReplicatedStorage/items/i4") ~= nil)
c.sync:choose(c.plan_now.conflicts, "studio")
run(4)
same_everywhere("chosen: file is written back", "src/shared/items/i4.luau", "return 4")
quiet("after reconnect")

-- another (empty) place: the old base must not turn into deletes
local old_game = game
game = roblox.Instance.new("DataModel")
game:GetService("ServerScriptService")
game:GetService("ReplicatedStorage")
c.place = 2
local wrong = c:connect()
check("other place: nothing deleted, everything is a choice", #wrong.trash == 0 and #wrong.conflicts > 10 and c:read("src/shared/items/i5.luau") == "return 5")
check("other place: still empty", #game:GetService("ReplicatedStorage"):GetChildren() == 0)
c.sync:choose(c.plan_now.conflicts, "disk")
c:tick()
check("chosen: files fill the empty place", find("ReplicatedStorage/items/i5") ~= nil)
game = old_game

-- 7. PACKAGES, DATA, MODELS, STUDIO-ONLY -------------------------

reset()
a, b = machine("a"), machine("b")
for _, m in { a, b } do
	m:write("src/shared/config.json", '{"x":1}')
	m:write("Packages/_Index/p@1/p/default.project.json", '{"name":"p","tree":{"$path":"src"}}')
	m:write("Packages/_Index/p@1/p/src/init.luau", "return 'p'")
	m:write("Packages/P.lua", "return require(script.Parent._Index)")
end
a:connect()
a.sync:choose(a.plan_now.conflicts, "disk")
a:tick()
check("empty place filled with packages", find("ReplicatedStorage/Packages/_Index/p@1/p") ~= nil and find("ReplicatedStorage/config") ~= nil)
b:connect()
all = { a, b }
quiet("packages")
find("ReplicatedStorage/Packages/_Index/p@1/p").Source = "return 'hacked'"
find("ReplicatedStorage/config").Source = "return {}"
find("ReplicatedStorage/Packages/P").Parent = nil
run(6)
same_everywhere("package file untouched", "Packages/_Index/p@1/p/src/init.luau", "return 'p'")
same_everywhere("package link untouched", "Packages/P.lua", "return require(script.Parent._Index)")
same_everywhere("json untouched", "src/shared/config.json", '{"x":1}')
check("reported as skipped", #a.plan_now.skip == 3 and #a.plan_now.conflicts == 0)

local model = studio(`{S}/NPC`, "Model")
studio(`{S}/NPC/brain`, "Script", "print('brain')")
studio(`{S}/dup`, "ModuleScript", "return 1")
studio(`{S}/dup`, "ModuleScript", "return 2")
studio(`{S}/bad:name`, "ModuleScript", "return 3")
run(5)
check("script in a model stays studio-only", a.plan_now.studio_only >= 1 and a:read("src/server/NPC/brain.server.luau") == nil)
check("two with one name: not guessed", a:read("src/server/dup.luau") == nil)
check("bad file name refused once", #a.plan_now.skip == 4)
a:write("src/shared/note.txt", "hello")
run(3)
check("model file created in studio", find("ReplicatedStorage/note") ~= nil)
find("ReplicatedStorage/note").Parent = nil
run(5)
check("model deleted in studio stays deleted", find("ReplicatedStorage/note") == nil and a:read("src/shared/note.txt") == "hello")

fs.removeDir(ROOT)
if failures > 0 then
	error(`{failures} of {checks} team checks failed`)
end
print(`all {checks} team tests passed`)
