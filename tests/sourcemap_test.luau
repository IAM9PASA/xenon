-- run: lune run tests/sourcemap_test.luau   (from the xenon folder)
-- xenon sourcemap: rojo / luau-lsp format, built from the same mapping as serve

local fs = require("@lune/fs")
local serde = require("@lune/serde")

local sourcemap = require("../src/sourcemap")

local ROOT = "tests/_sourcemap_fixture"
if fs.isDir(ROOT) then
	fs.removeDir(ROOT)
end

local function write(path, text)
	local dir = path:match("^(.*)/")
	if dir then
		fs.writeDir(ROOT .. "/" .. dir)
	end
	fs.writeFile(ROOT .. "/" .. path, text)
end

write("src/server/main.server.luau", "print('server')")
write("src/shared/Util/init.luau", "return {}")
write("src/shared/Util/math.luau", "return {}")
write("src/shared/config.json", '{"a": 1}')
write("src/shared/notes.txt", "hello")
write("src/shared/empty/.gitkeep", "")
write("Packages/vide.lua", 'return require(script.Parent._Index["centau_vide@0.3.1"]["vide"])')
write("Packages/_Index/centau_vide@0.3.1/vide/default.project.json", '{"name":"vide","tree":{"$path":"src"}}')
write("Packages/_Index/centau_vide@0.3.1/vide/src/init.luau", "return {}")
write("default.project.json", serde.encode("json", {
	name = "sourcemap-fixture",
	tree = {
		["$className"] = "DataModel",
		ReplicatedStorage = {
			["$path"] = "src/shared",
			Packages = { ["$path"] = "Packages" },
		},
		ServerScriptService = { ["$path"] = "src/server" },
		Workspace = { ["$properties"] = {} },
	},
}))

local failures = 0
local function check(label, ok)
	if not ok then
		failures += 1
		print("FAIL", label)
	end
end

local function child(node, name)
	for _, c in node and node.children or {} do
		if c.name == name then
			return c
		end
	end
	return nil
end

local function at(node, ...)
	for _, name in { ... } do
		node = child(node, name)
	end
	return node
end

-- default: scripts only
local root = sourcemap.build(ROOT .. "/default.project.json")
check("root is the DataModel", root.className == "DataModel" and root.name == "sourcemap-fixture")
check("root filePaths is the project file", root.filePaths and root.filePaths[1] == "default.project.json")
local rs = child(root, "ReplicatedStorage")
check("service node with its class", rs and rs.className == "ReplicatedStorage" and rs.filePaths == nil)
local main = at(root, "ServerScriptService", "main")
check("server script", main and main.className == "Script" and main.filePaths[1] == "src/server/main.server.luau")
local util = at(root, "ReplicatedStorage", "Util")
check("init module = the folder", util and util.className == "ModuleScript" and util.filePaths[1] == "src/shared/Util/init.luau")
check("child of init module", at(util, "math") and at(util, "math").filePaths[1] == "src/shared/Util/math.luau")
check(".json data module", at(rs, "config") and at(rs, "config").className == "ModuleScript")
check("non-script left out by default", at(rs, "notes") == nil)
check("folder without scripts left out", at(rs, "empty") == nil)
check("service without scripts left out", child(root, "Workspace") == nil)
local vide = at(rs, "Packages", "_Index", "centau_vide@0.3.1", "vide")
check("wally package module", vide and vide.className == "ModuleScript" and vide.filePaths[1] == "Packages/_Index/centau_vide@0.3.1/vide/src/init.luau")
check("children sorted", rs and rs.children[1].name < rs.children[#rs.children].name)

-- --include-non-scripts
local full = sourcemap.build(ROOT .. "/default.project.json", true)
local notes = at(full, "ReplicatedStorage", "notes")
check("non-script included", notes and notes.className == "StringValue" and notes.filePaths[1] == "src/shared/notes.txt")
check("empty folder included", at(full, "ReplicatedStorage", "empty") ~= nil)
check("service from the project tree included", child(full, "Workspace") and child(full, "Workspace").className == "Workspace")

-- encodes to json luau-lsp can read back
local decoded = serde.decode("json", sourcemap.encode(root))
check("round trips as json", decoded.name == "sourcemap-fixture" and type(decoded.children) == "table")

fs.removeDir(ROOT)
print(failures == 0 and "all sourcemap tests passed" or `{failures} sourcemap test(s) failed`)
if failures > 0 then
	error("sourcemap tests failed")
end
