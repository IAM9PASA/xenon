-- xenon commit "message": commit + push from any computer of the team, without git pull.
--
-- team mode copies scripts between computers, git does not know that: after a teammate pushed, `git push`
-- here is rejected and `git pull` calls the same work a conflict (its <<<<<<< lines would reach the whole team).
-- so this never merges history. it compares three states of every file GitHub changed since we last matched:
--   base (last commit both have), theirs (GitHub), mine (this folder),
-- moves the branch to GitHub's commit without touching files, and commits what is left as one commit on top.
--   only theirs changed   script kept in sync by team mode -> stop (it would undo them)
--                         anything else (.json, .toml, Wally, no team mode) -> take GitHub's
--   both changed          synced script that has all of theirs in it -> mine is newer, commit it
--                         anything else -> merge when no line clashes, or stop
-- a stop changes nothing. --mine commits this folder's version of the files it stopped at.
--
-- deps = {
--   cwd, message: string?, check: boolean, mine: boolean,
--   exec = (args, options: { cwd, env? }) -> { ok, code, stdout, stderr }   runs git
--          (no stdin: lune on windows sometimes delivers it empty, so text goes through files in .git)
--   info = () -> table?      GET /info?rescan=1 of the running server, nil when there is none
--   sleep = (seconds) -> (), print = (text) -> (),
-- }

local fs = require("@lune/fs")

local pull = require("./pull")

local SYNC_TRIES = 20 -- half seconds to wait for studio before giving up
local SETTLE = 6 -- seconds a teammate's last save needs to get here through studio
local PUSH_TRIES = 3
local SHOW = 15
local GONE = "000000"
local EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
local BEFORE = "refs/xenon/before-commit" -- where the branch was, to get replaced local commits back

local commit = {}

local function trim(text: string?): string
	return ((text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function clean(path: string): string
	return (path:gsub("\\", "/"):gsub("/%./", "/"):gsub("^%./", ""):gsub("/+$", ""))
end

-- `git diff-tree -r -z --raw` -> { [path] = { mode, sha } }, mode GONE when the file is not in the second tree
function commit.parse_raw(text: string): { [string]: { mode: string, sha: string } }
	local out = {}
	local parts = text:split("\0")
	for i = 1, #parts - 1, 2 do
		local mode, sha = parts[i]:match("^:%d+ (%d+) %x+ (%x+) ")
		if mode then
			out[parts[i + 1]] = { mode = mode, sha = sha }
		end
	end
	return out
end

local function sorted_keys(map): { string }
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

function commit.run(deps): boolean
	local say = deps.print
	local top = deps.cwd

	local function git(args: { string }, options)
		options = options or {}
		return deps.exec(args, { cwd = top, env = options.env })
	end
	-- for steps that only fail when something is really wrong
	local function must(args: { string }, options): string
		local result = git(args, options)
		if not result.ok then
			error({ git = `git {args[1]} failed:\n{trim(result.stderr)}` })
		end
		return result.stdout
	end
	local function rev(name: string): string?
		local result = git({ "rev-parse", "-q", "--verify", name .. "^{commit}" })
		return result.ok and trim(result.stdout) or nil
	end
	local function stop(message: string)
		error({ git = message })
	end

	-- STUDIO -------------------------

	local game_dir = "" -- the game folder inside the repository, "game/" or ""
	local synced = nil -- (repo path) -> is it a script team mode keeps equal everywhere. nil: team mode is not on

	-- the server that runs for this repository, with studio connected in team mode and done syncing
	local function check_studio()
		synced = nil
		local info = deps.info()
		if not info or not info.folder then
			return
		end
		local function ask(what: string): string?
			local result = deps.exec({ "rev-parse", what }, { cwd = info.folder })
			return result.ok and (result.stdout:gsub("[\r\n]+$", "")) or nil
		end
		if ask("--show-toplevel") ~= top then
			return -- another game
		end
		local plugin = info.plugin or {}
		if not plugin.connected or not plugin.team then
			return
		end

		local tries = 0
		while not plugin.in_sync or plugin.team_busy do
			if not plugin.connected then
				stop("Studio disconnected. press Connect and run it again")
			elseif plugin.pending_review then
				stop("Studio is waiting for your answer. press Apply or Cancel in the plugin, then run it again")
			elseif (plugin.conflicts or 0) > 0 then
				stop(`{plugin.conflicts} script(s) wait for a choice in the plugin (Use Studio / Use my file). pick one, then run it again`)
			elseif tries >= SYNC_TRIES then
				stop("Studio and your files are still syncing. run it again in a moment")
			end
			tries += 1
			deps.sleep(0.5)
			info = deps.info() or stop("xenon serve stopped. start it and run this again")
			plugin = info.plugin or {}
		end

		local base = clean(info.folder)
		local prefix = ask("--show-prefix") or ""
		game_dir = prefix
		local dirs = {}
		for _, dir in info.dirs or {} do
			table.insert(dirs, clean(dir) .. "/")
		end
		synced = function(path: string): boolean
			local lower = path:lower()
			if path:sub(1, #prefix) ~= prefix or not (lower:match("%.luau?$") or lower:match("%.meta%.json$")) then
				return false
			end
			local inside = path:sub(#prefix + 1)
			for _, dir in dirs do
				if inside:sub(1, #dir) == dir then
					local file = `{base}/{inside}`
					return (pull.writable_dir({ base_dir = base }, (file:match("^(.*)/"))))
				end
			end
			return false
		end
	end

	-- GIT -------------------------

	local git_dir

	-- this folder as a tree, everything `git add -A` would take. the real index stays as it is
	local function folder_tree(): string
		local temp = git_dir .. "/xenon-index"
		if fs.isFile(temp) then
			fs.removeFile(temp)
		end
		local env = { GIT_INDEX_FILE = temp }
		-- a new index knows no file times, so every file is read. a copy of the real one is faster but wrong:
		-- the copy is newer than a file saved just now, and git then skips an edit that keeps the size
		if rev("HEAD") then
			must({ "read-tree", "HEAD" }, { env = env })
		end
		must({ "add", "-A" }, { env = env })
		local tree = trim(must({ "write-tree" }, { env = env }))
		fs.removeFile(temp)
		return tree
	end

	local function changes(from: string, to: string)
		return commit.parse_raw(must({ "diff-tree", "-r", "-z", "--raw", "--no-renames", from, to }))
	end

	local function with_file(text: string, use: (file: string) -> any): any
		local file = git_dir .. "/xenon-text"
		fs.writeFile(file, text)
		local out = use(file)
		fs.removeFile(file)
		return out
	end

	-- three-way merge of blobs. ours: lines that clash keep mine. nil = clash (or not text)
	local function merge(mine: string, base: string?, theirs: string, ours: boolean): string?
		local files = {}
		for name, sha in { mine = mine, base = base or "", theirs = theirs } do
			files[name] = `{git_dir}/xenon-{name}`
			fs.writeFile(files[name], sha ~= "" and must({ "cat-file", "blob", sha }) or "")
		end
		local args = { "merge-file", "-p", files.mine, files.base, files.theirs }
		if ours then
			table.insert(args, 2, "--ours")
		end
		local result = git(args)
		for _, file in files do
			fs.removeFile(file)
		end
		if not result.ok then
			return nil
		end
		return with_file(result.stdout, function(file)
			return trim(must({ "hash-object", "-w", "--no-filters", file }))
		end)
	end

	-- what to do with the files GitHub changed since base
	local function compare(base: string, theirs: string)
		local plan = { take = {}, stops = {}, newer = {}, fresh = false }
		local tree = folder_tree()
		local upstream, mine = changes(base, theirs), changes(base, tree)
		-- packages a teammate added are not on this disk yet, so GitHub's list of files says what is one
		local packages = {}
		for path in must({ "ls-tree", "-r", "-z", "--name-only", theirs }):gmatch("[^%z]+") do
			local dir = path:match("^(.-)/_Index/") or path:match("^(.*)/default%.project%.json$")
			if dir and `{dir}/` ~= game_dir then
				packages[dir] = true
			end
		end
		local function in_package(path: string): boolean
			local dir = path:match("^(.*)/")
			while dir do
				if packages[dir] then
					return true
				end
				dir = dir:match("^(.*)/")
			end
			return false
		end

		local base_blobs = commit.parse_raw(must({ "diff-tree", "-r", "-z", "--raw", "--no-renames", theirs, base }))
		for _, path in sorted_keys(upstream) do
			local their, my = upstream[path], mine[path]
			if my and my.sha == their.sha then
				continue -- came here through studio already
			end
			local script = synced ~= nil and synced(path) and not in_package(path)
			if script then
				plan.fresh = true -- a teammate's save may still be on its way
			end
			local base_blob = base_blobs[path] and base_blobs[path].mode ~= GONE and base_blobs[path].sha or nil

			if their.mode == "160000" or (my and my.mode == "160000") then
				table.insert(plan.stops, { path = path, why = "a submodule, use git for this one" })
			elseif not my then
				if script and not path:lower():match("%.meta%.json$") then
					table.insert(plan.stops, { path = path, why = "yours is older than GitHub's", gone = their.mode == GONE })
				elseif not base_blob and fs.isFile(`{top}/{path}`) then
					table.insert(plan.stops, { path = path, why = "on GitHub now, but here it is ignored by .gitignore" })
				else
					plan.take[path] = their
				end
			elseif my.mode == GONE or their.mode == GONE then
				local why = my.mode == GONE and "you deleted it, someone changed it on GitHub" or "someone deleted it on GitHub, you changed it"
				table.insert(plan.stops, { path = path, why = why, gone = their.mode == GONE })
			elseif script then
				if merge(my.sha, base_blob, their.sha, true) == my.sha then
					table.insert(plan.newer, path)
				else
					table.insert(plan.stops, { path = path, why = "GitHub has changes that are not in your file" })
				end
			else
				local merged = merge(my.sha, base_blob, their.sha, false)
				if not merged then
					table.insert(plan.stops, { path = path, why = "you and someone else changed the same lines" })
				elseif merged ~= my.sha then
					plan.take[path] = { mode = my.mode, sha = merged, merged = true }
				end
			end
		end
		return plan
	end

	-- the index is at GitHub's commit now: put the taken files into it and into the folder
	local function take_files(files)
		local added, paths = {}, {}
		for _, path in sorted_keys(files) do
			local file = files[path]
			if file.mode == GONE then
				-- before the writes: on windows Shop.luau and shop.luau are one file
				if fs.isFile(`{top}/{path}`) then
					fs.removeFile(`{top}/{path}`)
				end
				local dir = path:match("^(.*)/")
				while dir and fs.isDir(`{top}/{dir}`) and #fs.readDir(`{top}/{dir}`) == 0 do
					fs.removeDir(`{top}/{dir}`)
					dir = dir:match("^(.*)/")
				end
			else
				table.insert(added, "--cacheinfo")
				table.insert(added, `{file.mode},{file.sha},{path}`)
				table.insert(paths, path)
			end
		end
		-- a few at a time: windows allows 32 KB per command
		for i = 1, #paths, 50 do
			local last = math.min(i + 49, #paths)
			must(table.move(added, i * 2 - 1, last * 2, 4, { "update-index", "--add", "--replace" }))
			must(table.move(paths, i, last, 4, { "checkout-index", "-f", "--" }))
		end
	end

	local function show(title: string, list: { string })
		if #list == 0 then
			return
		end
		say(title)
		for i = 1, math.min(#list, SHOW) do
			say("  " .. list[i])
		end
		if #list > SHOW then
			say(`  ... and {#list - SHOW} more`)
		end
	end

	-- FLOW -------------------------

	local function flow(): boolean
		local ran, found = pcall(git, { "rev-parse", "--show-toplevel" })
		if not ran then
			stop("git is not installed. get it from https://git-scm.com")
		elseif not found.ok then
			stop(`{deps.cwd} is not a git repository`)
		end
		top = (found.stdout:gsub("[\r\n]+$", ""))
		git_dir = (must({ "rev-parse", "--absolute-git-dir" }):gsub("[\r\n]+$", ""))

		for _, name in { "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply" } do
			local path = `{git_dir}/{name}`
			if fs.isFile(path) or fs.isDir(path) then
				local kind = name:lower():match("^%a+"):gsub("cherry", "cherry-pick")
				stop(`a git {kind} is half done here. finish it, or undo it: git {kind} --abort`)
			end
		end
		local head_ref = git({ "symbolic-ref", "-q", "--short", "HEAD" })
		if not head_ref.ok then
			stop("you are looking at an old commit, not at a branch. go back first: git switch main")
		end
		local branch = trim(head_ref.stdout)
		if not deps.check and not git({ "var", "GIT_COMMITTER_IDENT" }).ok then
			stop('git does not know who you are yet:\n  git config --global user.name "your name"\n  git config --global user.email "you@example.com"')
		end

		local remote = trim(git({ "config", `branch.{branch}.remote` }).stdout)
		local remote_ref = trim(git({ "config", `branch.{branch}.merge` }).stdout)
		local has_upstream = remote ~= "" and remote_ref ~= ""
		if not has_upstream then
			local remotes = trim(must({ "remote" })):split("\n")
			remote = table.find(remotes, "origin") and "origin" or #remotes == 1 and trim(remotes[1]) or ""
			remote_ref = "refs/heads/" .. branch
		end

		-- newest commit of our branch on GitHub, nil when the branch is not there yet
		local function fetch(): string?
			if remote == "" then
				return nil
			end
			local listed = git({ "ls-remote", "--exit-code", remote, remote_ref })
			if listed.code == 2 then
				return nil
			elseif not listed.ok then
				stop(`can't reach {remote}, nothing was changed:\n{trim(listed.stderr)}`)
			end
			must({ "fetch", "-q", remote, remote_ref })
			return rev("FETCH_HEAD")
		end

		local included = {} -- titles of local commits that become part of this one
		for attempt = 1, PUSH_TRIES do
			check_studio()
			local theirs = fetch()
			local head = rev("HEAD")
			if theirs and not head then
				stop("this folder has no commits, but GitHub does. start from a clone: git clone <address>")
			end

			local target = head
			local plan = nil
			if theirs and head and theirs ~= head and not git({ "merge-base", "--is-ancestor", theirs, head }).ok then
				local base = trim(git({ "merge-base", head, theirs }).stdout)
				if base == "" then
					stop("this folder and GitHub have nothing in common. is this the right repository?")
				end
				plan = compare(base, theirs)
				if plan.fresh and synced then
					say(`[xenon] GitHub is ahead, waiting {SETTLE} s for the last changes to arrive through Studio`)
					deps.sleep(SETTLE)
					check_studio()
					plan = compare(base, theirs)
				end
				target = theirs
				if #plan.stops > 0 and not deps.mine then
					local lines = {}
					for _, item in plan.stops do
						table.insert(lines, `{item.path}  ({item.why})`)
					end
					show("[xenon] stopped, nothing was changed. committing now would undo a teammate's work:", lines)
					local example = plan.stops[1]
					say("for each file, pick one:")
					say(if example.gone
						then "  - GitHub deleted it and that is right: delete your file"
						else `  - GitHub's version is right: git restore --source={theirs:sub(1, 10)} -- "{example.path}"`)
					say('  - your version is right (or you put both together in it): run this again with --mine')
					if not synced then
						say("with Team mode: connect the plugin first, scripts usually sort themselves out then")
					end
					return false
				end
			end

			local tree = folder_tree()
			local from = plan and theirs or head
			local taken = plan and plan.take or {}
			local files = {}
			local mark = { A = "+", D = "-" }
			for line in must({ "-c", "core.quotePath=false", "diff-tree", "-r", "--no-renames", "--name-status", from or EMPTY_TREE, tree }):gmatch("[^\r\n]+") do
				local kind, path = line:match("^(%a)%s+(.*)$")
				if path and not (taken[path] and not taken[path].merged) then
					table.insert(files, `{mark[kind] or "~"} {path}`)
				end
			end

			if deps.check then
				show(`[xenon] would commit {#files} file(s) on {branch}:`, files)
				show("[xenon] would take from GitHub first:", sorted_keys(taken))
				if #files == 0 then
					say("[xenon] nothing to commit")
				end
				return true
			end
			if #files > 0 and trim(deps.message) == "" then
				stop('say what changed: xenon commit "shop: new item list"')
			end

			local ahead = head ~= nil and (theirs == nil or theirs ~= head)
			if plan then
				for title in must({ "log", "--reverse", "--format=%s", `{theirs}..{head}` }):gmatch("[^\r\n]+") do
					table.insert(included, title)
				end
				must({ "update-ref", BEFORE, head :: string })
				must({ "reset", "-q", theirs :: string })
				take_files(taken)
				ahead = false
			end
			show("[xenon] taken from GitHub:", sorted_keys(taken))
			if plan and #plan.newer > 0 then
				show("[xenon] also changed on GitHub, yours is newer:", plan.newer)
			end

			must({ "add", "-A" })
			local made = false
			if #files > 0 and not (target and git({ "diff", "--cached", "--quiet" }).ok) then
				local message = trim(deps.message)
				if #included > 0 then
					message ..= "\n\nAlso in here:\n- " .. table.concat(included, "\n- ")
				end
				local result = with_file(message .. "\n", function(file)
					return git({ "commit", "-q", "-F", file })
				end)
				if not result.ok then
					if plan then
						git({ "reset", "-q", head :: string })
					end
					stop(`git did not accept the commit:\n{trim(result.stderr .. "\n" .. result.stdout)}`)
				end
				made = true
				show(`[xenon] committed {#files} file(s):`, files)
				if #included > 0 then
					say(`[xenon] {#included} commit(s) that were only on this computer are part of it (the old ones: {BEFORE})`)
				end
			end

			if remote == "" then
				say(made and "[xenon] this repository has no GitHub address yet, so it is only on this computer" or "[xenon] nothing to commit")
				return true
			elseif not made and not ahead then
				say(plan and "[xenon] nothing of yours to commit, you are up to date with GitHub now" or "[xenon] nothing to commit, GitHub has everything")
				return true
			end

			local push = { "push", "-q", remote, `HEAD:{remote_ref}` }
			if not has_upstream then
				table.insert(push, 2, "-u")
			end
			local pushed = git(push)
			if pushed.ok then
				say(`[xenon] pushed to {remote} ({branch})`)
				return true
			end
			-- someone was faster: take our commit back (files stay) and do it again on top of theirs
			local reached, now = pcall(fetch)
			if not reached or now == theirs or attempt == PUSH_TRIES then
				say(`[xenon] the commit is on this computer, but the push failed:\n{trim(pushed.stderr)}\nfix that, then run: xenon commit`)
				return false
			end
			say("[xenon] someone pushed at the same moment, doing it again on top of theirs")
			if made and target then
				must({ "reset", "-q", target })
			end
		end
		return false
	end

	local ok, result = pcall(flow)
	if ok then
		return result
	end
	if type(result) == "table" and result.git then
		say("[xenon] " .. result.git)
		return false
	end
	error(result, 0)
end

return commit
