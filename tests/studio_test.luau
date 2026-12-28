-- run: lune run tests/studio_test.luau   (from tools/xenon)
-- xenon studio without starting rustudio: which place, which port, which plugin copy

local fs = require("@lune/fs")
local net = require("@lune/net")
local roblox = require("@lune/roblox")

local studio = require("../src/studio")
local plugin_model = require("../src/plugin_model")

local ROOT = "tests/_studio_fixture"
if fs.isDir(ROOT) then
	fs.removeDir(ROOT)
end
fs.writeDir(ROOT)

local failures = 0
local function check(label, ok)
	if not ok then
		failures += 1
		print("FAIL", label)
	end
end

check("no place: nil + why", (studio.find_place(ROOT)) == nil)
fs.writeFile(ROOT .. "/game.rbxl", "")
fs.writeFile(ROOT .. "/model.rbxm", "")
check("the only place", studio.find_place(ROOT) == ROOT .. "/game.rbxl")
fs.writeFile(ROOT .. "/old.rbxlx", "")
local place, why = studio.find_place(ROOT)
check("several places: never guess", place == nil and why:find("old.rbxlx", 1, true) ~= nil)

check("light draws nothing", table.find(studio.arguments("a", "b", false), "--no-render") ~= nil)
check("view draws", table.find(studio.arguments("a", "b", true), "--headless") ~= nil)

local first = studio.free_port(41200, {})
local used = net.serve(first, function()
	return "x"
end)
check("a used port is skipped", studio.free_port(first, {}) > first)
used.stop()
check("a known port is skipped", studio.free_port(first, { [first] = true }) > first)

local normal = roblox.deserializeModel(plugin_model())[1]
check("the installed plugin has no launch module", normal:FindFirstChild("launch") == nil and normal:FindFirstChild("tree") ~= nil)
local launched = roblox.deserializeModel(plugin_model({ port = 40001 }))[1]
check("launch carries the port", launched.launch.Source == "return { port = 40001 }")

fs.removeDir(ROOT)
if failures > 0 then
	error(failures .. " studio tests failed")
end
print("all studio tests passed")
