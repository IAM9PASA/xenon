-- run: lune run tests/commit_test.luau   (from the xenon folder, needs git)
-- xenon commit with real git: three computers (a, b, c) and one bare repository as GitHub.
-- team mode is played by share(): it copies the scripts under src/ from one computer to the others.

local fs = require("@lune/fs")
local process = require("@lune/process")

local commit = require("../src/commit")

local ROOT = process.cwd:gsub("\\", "/"):gsub("/+$", "") .. "/tests/_commit_fixture"

local failures, checks = 0, 0
local said = "" -- what the last xenon commit printed
local function check(label, ok)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL", label .. "\n" .. said)
	end
end

local ENV = { GIT_CONFIG_GLOBAL = ROOT .. "/gitconfig", GIT_CONFIG_NOSYSTEM = "1", LC_ALL = "C" }

local function exec(args, options)
	local env = table.clone(ENV)
	for key, value in options.env or {} do
		env[key] = value
	end
	return process.exec("git", args, { cwd = options.cwd, env = env })
end

local function git(dir: string, ...): string
	local result = exec({ ... }, { cwd = `{ROOT}/{dir}` })
	if not result.ok then
		error(`git {table.concat({ ... }, " ")} in {dir}: {result.stderr}`)
	end
	return (result.stdout:gsub("%s+$", ""))
end

local function write(dir: string, path: string, text: string)
	local full = `{ROOT}/{dir}/{path}`
	fs.writeDir((full:match("^(.*)/")))
	fs.writeFile(full, text)
end

local function read(dir: string, path: string): string?
	local full = `{ROOT}/{dir}/{path}`
	return fs.isFile(full) and fs.readFile(full) or nil
end

local function on_github(path: string): string?
	local result = exec({ "show", "main:" .. path }, { cwd = ROOT .. "/github" })
	return result.ok and result.stdout or nil
end

local function wipe()
	if not fs.isDir(ROOT) then
		return
	end
	if process.os == "windows" then
		process.exec("attrib", { "-R", (ROOT:gsub("/", "\\")) .. "\\*", "/S" }) -- git objects are read-only
	end
	fs.removeDir(ROOT)
end

-- scripts of `from` go to the others, like team mode does through studio
local function share(from: string)
	local function scripts(dir: string)
		local out = {}
		local function walk(path: string)
			for _, name in fs.isDir(`{ROOT}/{dir}/{path}`) and fs.readDir(`{ROOT}/{dir}/{path}`) or {} do
				local inside = `{path}/{name}`
				if fs.isDir(`{ROOT}/{dir}/{inside}`) then
					walk(inside)
				elseif name:match("%.luau$") then
					out[inside] = read(dir, inside)
				end
			end
		end
		walk("src")
		return out
	end
	local source = scripts(from)
	for _, to in { "a", "b", "c" } do
		if to ~= from then
			for path in scripts(to) do
				if not source[path] then
					fs.removeFile(`{ROOT}/{to}/{path}`)
				end
			end
			for path, text in source do
				write(to, path, text)
			end
		end
	end
end

local START = {
	["src/shop.luau"] = "local shop = {}\nshop.price = 1\nshop.a = 1\nshop.b = 1\nshop.c = 1\nshop.d = 1\nshop.name = 'x'\nreturn shop\n",
	["src/other.luau"] = "return 1\n",
	["src/old.luau"] = "return 'old'\n",
	["src/items.json"] = '{\n  "sword": 1,\n  "a": 1,\n  "b": 1,\n  "c": 1,\n  "shield": 1\n}\n',
	["tools/build.luau"] = "return 'build'\n",
	["note ไทย.txt"] = "hello\n",
	[".gitignore"] = ".xenon\n*.log\n",
}

local function fresh()
	wipe()
	fs.writeDir(ROOT)
	fs.writeFile(ROOT .. "/gitconfig", "[user]\n\tname = tester\n\temail = tester@example.com\n[init]\n\tdefaultBranch = main\n[core]\n\tautocrlf = false\n")
	exec({ "init", "-q", "--bare", "github" }, { cwd = ROOT })
	exec({ "clone", "-q", "github", "a" }, { cwd = ROOT })
	git("a", "symbolic-ref", "HEAD", "refs/heads/main")
	for path, text in START do
		write("a", path, text)
	end
	git("a", "add", "-A")
	git("a", "commit", "-q", "-m", "start")
	git("a", "push", "-q", "-u", "origin", "main")
	for _, name in { "b", "c" } do
		exec({ "clone", "-q", "github", name }, { cwd = ROOT })
	end
end

-- options: team (default true), plugin (overrides), message, check, mine, sleep, exec
local function run(dir: string, options): boolean
	options = options or {}
	said = ""
	return commit.run({
		cwd = `{ROOT}/{options.cwd or dir}`,
		message = options.message or "work of " .. dir,
		check = options.check == true,
		mine = options.mine == true,
		exec = options.exec or exec,
		info = function()
			if options.team == false then
				return nil
			end
			local plugin = { connected = true, team = true, team_busy = false, in_sync = true, conflicts = 0 }
			for key, value in options.plugin or {} do
				plugin[key] = value
			end
			return { folder = `{ROOT}/{options.folder or dir}`, dirs = { "src", "Packages" }, plugin = plugin }
		end,
		sleep = options.sleep or function() end,
		print = function(text)
			said ..= text .. "\n"
		end,
	})
end

local function has(text: string): boolean
	return said:find(text, 1, true) ~= nil
end

-- nothing in the folder or the history moved
local function state(dir: string): string
	return git(dir, "rev-parse", "HEAD") .. git(dir, "status", "--porcelain") .. git(dir, "stash", "list")
end

-- a commits, then c -------------------------

fresh()
write("a", "src/shop.luau", START["src/shop.luau"]:gsub("price = 1", "price = 2"))
write("a", "src/new.luau", "return 'by a'\n")
fs.removeFile(ROOT .. "/a/src/old.luau")
write("a", "src/items.json", START["src/items.json"]:gsub('"sword": 1', '"sword": 9'))
share("a")
check("a commits", run("a") and has("pushed to origin"))
check("a: on github", on_github("src/new.luau") == "return 'by a'\n" and on_github("src/old.luau") == nil)

write("c", "src/shop.luau", read("c", "src/shop.luau"):gsub("price = 2", "price = 3"):gsub("'x'", "'c'"))
write("c", "src/c only.luau", "return 'by c'\n")
share("c")
check("c commits after a, same line changed again", run("c"))
check("c: newest script wins", on_github("src/shop.luau"):find("price = 3") ~= nil and on_github("src/shop.luau"):find("'c'") ~= nil)
check("c: a's data file is not undone", on_github("src/items.json"):find('"sword": 9') ~= nil and read("c", "src/items.json"):find('"sword": 9') ~= nil)
check("c: a's new file and delete stay", on_github("src/new.luau") ~= nil and on_github("src/old.luau") == nil)
check("c: only c's files are in the commit", git("c", "show", "--name-only", "--format=") == "src/c only.luau\nsrc/shop.luau")
check("c: author is c's own commit, on top of a's", git("c", "log", "--format=%s") == "work of c\nwork of a\nstart")
check("c: clean after", git("c", "status", "--porcelain") == "" and git("c", "rev-parse", "HEAD") == git("c", "rev-parse", "origin/main"))
check("no conflict lines anywhere", not read("c", "src/shop.luau"):find("<<<<", 1, true))

check("b has nothing of its own", run("b") and has("up to date with GitHub") and git("b", "status", "--porcelain") == "")
check("b: history caught up", git("b", "rev-parse", "HEAD") == git("c", "rev-parse", "HEAD") and read("b", "src/items.json"):find('"sword": 9') ~= nil)
check("nothing to commit", run("b") and has("GitHub has everything"))

-- plain git commit was rejected before -------------------------

fresh()
write("a", "src/shop.luau", START["src/shop.luau"]:gsub("price = 1", "price = 2"))
share("a")
run("a")
write("c", "src/shop.luau", read("c", "src/shop.luau"):gsub("price = 2", "price = 3"))
git("c", "add", "-A")
git("c", "commit", "-q", "-m", "plain git commit")
local lost = git("c", "rev-parse", "HEAD")
write("c", "src/other.luau", "return 2\n")
check("local commits are taken along", run("c") and has("only on this computer"))
check("local commits: all on github", on_github("src/shop.luau"):find("price = 3") ~= nil and on_github("src/other.luau") == "return 2\n")
check("local commits: title kept, old commit reachable", git("c", "log", "-1", "--format=%b"):find("plain git commit", 1, true) ~= nil and git("c", "rev-parse", "refs/xenon/before-commit") == lost)

-- would undo a teammate -------------------------

fresh()
write("a", "src/shop.luau", START["src/shop.luau"]:gsub("price = 1", "price = 2"))
run("a") -- not shared: c never got it
write("c", "src/other.luau", "return 3\n")
local before = state("c")
local waited = 0
local function count_sleep(seconds)
	waited += seconds
end
check("older script: stops", not run("c", { sleep = count_sleep }) and has("src/shop.luau") and has("older than GitHub"))
check("older script: waited for studio first", waited >= 5)
check("older script: nothing changed", state("c") == before and on_github("src/other.luau") == "return 1\n")
check("older script: --check also says so", not run("c", { check = true }) and state("c") == before)
check("older script: arrives while waiting", run("c", { sleep = function()
	write("c", "src/shop.luau", read("a", "src/shop.luau"))
end }) and on_github("src/shop.luau"):find("price = 2") ~= nil and on_github("src/other.luau") == "return 3\n")

write("a", "src/shop.luau", read("a", "src/shop.luau"):gsub("price = 2", "price = 5"))
write("a", "src/other.luau", "return 3\n")
run("a")
write("c", "src/shop.luau", read("c", "src/shop.luau"):gsub("'x'", "'c'"))
check("missing change in a file both edited: stops", not run("c") and has("not in your file"))
check("--mine commits my version", run("c", { mine = true }) and on_github("src/shop.luau"):find("price = 2") ~= nil and on_github("src/shop.luau"):find("'c'") ~= nil)

-- data files and scripts outside the mapped folders -------------------------

fresh()
write("a", "src/items.json", START["src/items.json"]:gsub('"sword": 1', '"sword": 9'))
write("a", "tools/build.luau", "return 'build 2'\n")
write("a", "Packages/net/init.luau", "return 'net'\n")
fs.writeDir(ROOT .. "/a/Packages/_Index")
write("a", "Packages/_Index/x.luau", "return 'x'\n")
fs.removeFile(ROOT .. "/a/note ไทย.txt")
run("a")
write("c", "src/items.json", START["src/items.json"]:gsub('"shield": 1', '"shield": 7'))
check("data file, different lines: both kept", run("c") and on_github("src/items.json"):find('"sword": 9') ~= nil and on_github("src/items.json"):find('"shield": 7') ~= nil)
check("data file: also in the folder", read("c", "src/items.json") == on_github("src/items.json"))
check("unmapped script comes from github", read("c", "tools/build.luau") == "return 'build 2'\n")
check("file deleted by a teammate goes", read("c", "note ไทย.txt") == nil)

write("a", "src/items.json", read("a", "src/items.json"):gsub('"a": 1', '"a": 2'))
run("a", { team = false })
write("c", "src/items.json", read("c", "src/items.json"):gsub('"a": 1', '"a": 3'))
before = state("c")
check("data file, same line: stops", not run("c") and has("same lines") and state("c") == before)
check("data file: no conflict lines written", not read("c", "src/items.json"):find("<<<<", 1, true))

write("a", "debug.log", "a\n")
git("a", "add", "-f", "debug.log")
git("a", "commit", "-q", "-m", "log")
git("a", "push", "-q")
write("c", "src/items.json", on_github("src/items.json"))
write("c", "debug.log", "mine\n")
check("ignored file of mine is not overwritten", not run("c") and has("debug.log") and read("c", "debug.log") == "mine\n")

-- without team mode it is a safe pull + commit -------------------------

fresh()
write("a", "src/shop.luau", START["src/shop.luau"]:gsub("price = 1", "price = 2"))
run("a", { team = false })
write("c", "src/shop.luau", START["src/shop.luau"]:gsub("'x'", "'c'"))
check("no team mode: script merged", run("c", { team = false }) and on_github("src/shop.luau"):find("price = 2") ~= nil and on_github("src/shop.luau"):find("'c'") ~= nil)
write("b", "src/shop.luau", START["src/shop.luau"]:gsub("price = 1", "price = 8"))
check("no team mode: clash stops", not run("b", { team = false }) and has("connect the plugin first"))
check("another game's server does not count", not run("b", { folder = "a" }) and has("connect the plugin first"))

-- studio is not ready -------------------------

fresh()
write("c", "src/other.luau", "return 4\n")
check("review open: stops", not run("c", { plugin = { in_sync = false, pending_review = true } }) and has("Apply or Cancel"))
check("conflict open: stops", not run("c", { plugin = { in_sync = false, conflicts = 2 } }) and has("2 script(s)"))
check("still syncing: stops", not run("c", { plugin = { team_busy = true } }) and has("still syncing"))
check("nothing went out", on_github("src/other.luau") == "return 1\n")
check("no message: asks for one", not run("c", { message = " " }) and has("xenon commit \""))
check("--check: shows, changes nothing", run("c", { check = true }) and has("~ src/other.luau") and on_github("src/other.luau") == "return 1\n" and git("c", "log", "--format=%s") == "start")

-- both push at the same moment -------------------------

fresh()
write("a", "src/new.luau", "return 'a'\n")
write("c", "src/c.luau", "return 'c'\n")
local raced = false
check("push race: done again on top", run("c", { team = false, exec = function(args, options)
	if args[1] == "push" and not raced then
		raced = true
		git("a", "add", "-A")
		git("a", "commit", "-q", "-m", "faster")
		git("a", "push", "-q")
	end
	return exec(args, options)
end }) and has("same moment"))
check("push race: one commit each", git("c", "log", "--format=%s") == "work of c\nfaster\nstart" and read("c", "src/new.luau") == "return 'a'\n")

-- push fails, commit stays, next run only pushes
write("c", "src/c.luau", "return 'c2'\n")
check("push refused: says so", not run("c", { exec = function(args, options)
	if args[1] == "push" then
		return { ok = false, code = 1, stdout = "", stderr = "protected branch" }
	end
	return exec(args, options)
end }) and has("protected branch"))
check("push refused: next run pushes it", run("c", { message = "" }) and on_github("src/c.luau") == "return 'c2'\n")

-- a commit hook says no: back to where it was
write("a", "src/a2.luau", "return 1\n")
write("a", ".git/hooks/pre-commit", "#!/bin/sh\necho no way\nexit 1\n")
if process.os ~= "windows" then
	process.exec("chmod", { "+x", ROOT .. "/a/.git/hooks/pre-commit" })
end
local head = git("a", "rev-parse", "HEAD")
check("hook: message shown, history back", not run("a", { team = false }) and has("no way") and git("a", "rev-parse", "HEAD") == head and read("a", "src/a2.luau") ~= nil)

-- a data file bigger than a pipe holds (64 KB), changed by both
fresh()
local big = {}
for i = 1, 12000 do
	big[i] = `  "item {i}": {i},`
end
write("a", "src/big.json", table.concat(big, "\n"))
run("a")
run("c")
big[5] = "  a"
write("a", "src/big.json", table.concat(big, "\n"))
run("a")
write("c", "src/big.json", read("c", "src/big.json"):gsub('"item 11000": 11000', "c"))
check("big data file: merged", run("c") and on_github("src/big.json"):find("  a\n", 1, true) ~= nil and on_github("src/big.json"):find("  c,", 1, true) ~= nil)

-- many files from github at once
fresh()
for i = 1, 120 do
	write("a", `assets/{i} file.txt`, `{i}\n`)
end
run("a", { message = "shop: ร้านค้าใหม่" })
write("c", "src/other.luau", "return 9\n")
check("120 files taken", run("c") and read("c", "assets/120 file.txt") == "120\n" and read("c", "assets/1 file.txt") == "1\n" and git("c", "status", "--porcelain") == "")
check("thai message", git("c", "log", "-2", "--format=%s") == "work of c\nshop: ร้านค้าใหม่")

-- repository shapes -------------------------

fresh()
write("c", "src/other.luau", "return 5\n")
check("run from a folder inside", run("c", { cwd = "c/src" }) and on_github("src/other.luau") == "return 5\n")
git("c", "switch", "-q", "-c", "feature")
write("c", "src/other.luau", "return 6\n")
check("new branch is pushed", run("c") and git("github", "rev-parse", "feature") == git("c", "rev-parse", "HEAD") and git("c", "rev-parse", "--abbrev-ref", "@{u}") == "origin/feature")
git("c", "checkout", "-q", "--detach")
check("not on a branch: stops", not run("c") and has("git switch"))
exec({ "init", "-q", "solo" }, { cwd = ROOT })
write("solo", "x.txt", "x\n")
check("first commit, no github", run("solo", { team = false }) and has("only on this computer") and git("solo", "log", "--format=%s") == "work of solo")

-- game in a folder of the repository
fresh()
for _, name in { "a" } do
	write(name, "game/src/x.luau", "return 1\n")
	write(name, "game/default.project.json", "{}\n")
	git(name, "add", "-A")
	git(name, "commit", "-q", "-m", "game")
	git(name, "push", "-q")
end
git("c", "pull", "-q")
write("a", "game/src/x.luau", "return 2\n")
run("a", { team = false })
check("game in a subfolder: its scripts are known", not run("c", { folder = "c/game" }) and has("game/src/x.luau  (yours is older"))

wipe()
if failures > 0 then
	error(`{failures} of {checks} commit checks failed`)
end
print(`all {checks} commit tests passed`)
