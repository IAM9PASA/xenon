-- run: lune run tests/update_test.luau   (from the xenon folder)
-- xenon update: version compare, rokit manifest rewrite, and the whole flow with fake github / files / rokit

local update = require("../src/update")

local failures = 0
local function check(label, ok)
	if not ok then
		failures += 1
		print("FAIL", label)
	end
end

-- versions
check("newer patch", update.newer("0.9.10", "0.9.9"))
check("newer minor", update.newer("1.0.0", "0.9.9"))
check("same is not newer", not update.newer("0.9.9", "0.9.9"))
check("older is not newer", not update.newer("0.9.8", "0.9.9"))
check("v prefix", update.newer("v0.9.10", "0.9.9"))
check("garbage is not newer", not update.newer("latest", "0.9.9"))

-- manifest rewrite
local manifest = '[tools]\nlune = "lune-org/lune@0.10.4"\nxenon = "IAM9PASA/xenon@0.9.8" # sync\n'
local text, old = update.rewrite(manifest, "0.9.10")
check("rewrite finds xenon", old == "0.9.8")
check("rewrite changes only xenon", text == '[tools]\nlune = "lune-org/lune@0.10.4"\nxenon = "IAM9PASA/xenon@0.9.10" # sync\n')
local _, none = update.rewrite('[tools]\nlune = "lune-org/lune@0.10.4"\n', "0.9.10")
check("rewrite: no xenon", none == nil)
local _, any_case = update.rewrite('[tools]\nxenon = "iam9pasa/xenon@0.9.8"\n', "0.9.10")
check("rewrite: owner in any case", any_case == "0.9.8")
local _, crlf = update.rewrite('[tools]\r\nxenon = "IAM9PASA/xenon@0.9.8"\r\n', "0.9.10")
check("rewrite: windows line endings", crlf == "0.9.8")

-- where rokit looks
local paths = update.manifest_paths("C:\\Users\\sigma\\game", "C:\\Users\\sigma")
check("windows: project folder first", paths[1] == "C:/Users/sigma/game/rokit.toml")
check("windows: walks up to the drive", table.find(paths, "C:/rokit.toml") ~= nil)
check("windows: global manifest last", paths[#paths - 1] == "C:/Users/sigma/.rokit/rokit.toml")
local unix = update.manifest_paths("/home/me/game/", "/home/me")
check("unix: project folder first", unix[1] == "/home/me/game/rokit.toml")
check("unix: root", table.find(unix, "/rokit.toml") ~= nil)
check("unix: global", table.find(unix, "/home/me/.rokit/rokit.toml") ~= nil)

-- the flow, with fakes
local function fake(options)
	local files = table.clone(options.files or {})
	local log, calls, plugin = {}, {}, 0
	local deps = {
		version = options.version or "0.9.9",
		cwd = "/home/me/game",
		home = "/home/me",
		bundled = options.bundled ~= false,
		check = options.check == true,
		latest = function()
			return options.latest, options.why
		end,
		read = function(path)
			return files[path]
		end,
		write = function(path, text)
			files[path] = text
		end,
		exec = function(program, args)
			table.insert(calls, program .. " " .. table.concat(args, " "))
			if program == "rokit" then
				return { ok = options.rokit_ok ~= false }
			elseif args[1] == "version" then
				return { ok = true, stdout = `xenon {options.runs or options.latest}\n` }
			end
			return { ok = true }
		end,
		install_plugin = function()
			plugin += 1
		end,
		print = function(line)
			table.insert(log, line)
		end,
	}
	local ok = update.run(deps)
	return ok, files, calls, plugin, table.concat(log, "\n")
end

local GLOBAL = "/home/me/.rokit/rokit.toml"
local PROJECT = "/home/me/game/rokit.toml"
local global_toml = '[tools]\nxenon = "IAM9PASA/xenon@0.9.9"\n'

local ok, files, calls, plugin = fake({ latest = "0.9.9", files = { [GLOBAL] = global_toml } })
check("up to date: ok, plugin reinstalled, nothing else", ok and plugin == 1 and #calls == 0 and files[GLOBAL] == global_toml)

ok, files, calls = fake({ latest = "0.9.10", check = true, files = { [GLOBAL] = global_toml } })
check("--check: reports, changes nothing", not ok and #calls == 0 and files[GLOBAL] == global_toml)

ok, files, calls, plugin = fake({ latest = "0.9.10", files = { [GLOBAL] = global_toml } })
check("global: manifest updated", ok and files[GLOBAL]:find("xenon@0.9.10", 1, true) ~= nil)
check("global: rokit install, then the new xenon installs its plugin", calls[1] == "rokit install" and calls[2] == "xenon version" and calls[3] == "xenon plugin" and plugin == 0)

local project_toml = '[tools]\nlune = "lune-org/lune@0.10.4"\nxenon = "IAM9PASA/xenon@0.9.8"\n'
local log
ok, files, calls, plugin, log = fake({ latest = "0.9.10", files = { [GLOBAL] = global_toml, [PROJECT] = project_toml } })
check("project + global: both updated", ok and files[PROJECT]:find("xenon@0.9.10", 1, true) ~= nil and files[GLOBAL]:find("xenon@0.9.10", 1, true) ~= nil)
check("project: says to commit it", log:find("commit " .. PROJECT, 1, true) ~= nil)
check("project: other tools untouched", files[PROJECT]:find("lune-org/lune@0.10.4", 1, true) ~= nil)

ok, files, calls = fake({ latest = "0.9.10", rokit_ok = false, files = { [GLOBAL] = global_toml } })
check("rokit install fails: manifest put back", not ok and files[GLOBAL] == global_toml and #calls == 1)

ok, files, calls = fake({ latest = "0.9.10", runs = "0.9.9", files = { [GLOBAL] = global_toml } })
check("still the old xenon after install: no plugin from it", not ok and table.find(calls, "xenon plugin") == nil)

ok, files, calls, plugin, log = fake({ latest = "0.9.10", files = {} })
check("not installed with rokit: explains, changes nothing", not ok and #calls == 0 and log:find("rokit add --global", 1, true) ~= nil)

ok, files, calls, plugin, log = fake({ latest = "0.9.10", bundled = false, files = { [GLOBAL] = global_toml } })
check("source checkout: git pull advice, nothing changed", not ok and #calls == 0 and files[GLOBAL] == global_toml and log:find("git pull", 1, true) ~= nil)

ok, files, calls, plugin = fake({ latest = nil, why = "offline", files = { [GLOBAL] = global_toml } })
check("github unreachable: changes nothing", not ok and #calls == 0 and plugin == 0)

print(failures == 0 and "all update tests passed" or `{failures} update test(s) failed`)
if failures > 0 then
	error("update tests failed")
end
