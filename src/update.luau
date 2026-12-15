-- xenon update: newest release from github -> the rokit manifests that pin xenon -> rokit install ->
-- the new xenon installs its own studio plugin.
--   xenon update            update the cli + plugin
--   xenon update --check    only say whether a newer version exists
-- a source checkout (bin/xenon launcher) is updated with git pull + install.sh instead.
--
-- everything that touches the outside (http, files, processes) comes in through `deps`, so
-- tests/update_test.luau runs the whole flow with fakes.

local serde = require("@lune/serde")

local REPO = "IAM9PASA/xenon"
local RELEASES = `https://github.com/{REPO}/releases`

local update = {}

-- "0.9.10" / "v0.9.10" -> { 0, 9, 10 }
function update.parse(version: string?): { number }?
	if type(version) ~= "string" then
		return nil
	end
	local parts = {}
	for part in (version:gsub("^v", "")):gmatch("[^%.]+") do
		local n = tonumber(part:match("^%d+"))
		if not n then
			return nil
		end
		table.insert(parts, n)
	end
	return #parts > 0 and parts or nil
end

-- a newer than b
function update.newer(a: string, b: string): boolean
	local pa, pb = update.parse(a), update.parse(b)
	if not pa or not pb then
		return false
	end
	for i = 1, math.max(#pa, #pb) do
		local x, y = pa[i] or 0, pb[i] or 0
		if x ~= y then
			return x > y
		end
	end
	return false
end

-- where rokit looks for tools, nearest first (rokit's own order: each folder up from cwd, then home)
function update.manifest_paths(cwd: string, home: string?): { string }
	local paths = {}
	local function add(dir: string, name: string)
		table.insert(paths, dir:sub(-1) == "/" and dir .. name or dir .. "/" .. name)
	end
	local dir = cwd:gsub("\\", "/")
	if #dir > 1 then
		dir = dir:gsub("/+$", "")
	end
	while true do
		add(dir, "rokit.toml")
		add(dir, "aftman.toml")
		local parent = dir:match("^(.*)/[^/]+$") -- "C:/a" -> "C:", "/a" -> "" (the root)
		if not parent then
			break
		end
		dir = parent == "" and "/" or parent
	end
	if home then
		home = home:gsub("\\", "/"):gsub("/+$", "")
		add(home, ".rokit/rokit.toml")
		add(home, ".aftman/aftman.toml")
	end
	return paths
end

-- points every `alias = "owner/xenon@x"` line at `version`. returns the new text and the old version
-- (nil when the file does not pin xenon)
function update.rewrite(text: string, version: string): (string, string?)
	local old
	local lines = text:split("\n")
	for i, line in lines do
		local before, repo, current, after = line:match('^(%s*[%w_%-]+%s*=%s*")([^"@]+)@([^"]+)(".*)$')
		if repo and repo:lower() == REPO:lower() then
			old = old or current
			lines[i] = before .. repo .. "@" .. version .. after
		end
	end
	return table.concat(lines, "\n"), old
end

-- newest release version from github (no "v"), or nil + why
function update.latest(net): (string?, string?)
	local ok, response = pcall(net.request, {
		url = `https://api.github.com/repos/{REPO}/releases/latest`,
		headers = { ["User-Agent"] = "xenon-cli", Accept = "application/vnd.github+json" },
	})
	if not ok then
		local message = tostring(response):match("[^\n]+") -- first line, without the stack trace
		return nil, message
	end
	if not response.ok then
		return nil, `github answered {response.statusCode}{response.statusCode == 403 and " (rate limit, try again later)" or ""}`
	end
	local decoded, data = pcall(serde.decode, "json", response.body)
	local tag = decoded and type(data) == "table" and data.tag_name
	if type(tag) ~= "string" then
		return nil, "unexpected answer from github"
	end
	return (tag:gsub("^v", "")), nil
end

--[[
	deps = {
		version: string,                 -- this xenon
		cwd: string, home: string?,      -- where the user ran it, their home folder
		bundled: boolean,                -- release exe (rokit) vs source checkout
		check: boolean,                  -- --check
		latest: () -> (string?, string?),
		read: (path) -> string?, write: (path, text) -> (),
		exec: (program, args) -> { ok: boolean, stdout: string? },  -- stdio shown to the user
		install_plugin: () -> (),        -- this xenon's plugin (when nothing newer exists)
		print: (string) -> (),
	}
	returns true when xenon is up to date at the end
]]
function update.run(deps): boolean
	local say = deps.print
	local latest, why = deps.latest()
	if not latest then
		say(`[xenon] could not check for a new version: {why}`)
		say(`  releases: {RELEASES}`)
		return false
	end

	if not update.newer(latest, deps.version) then
		say(`[xenon] xenon {deps.version} is the newest version`)
		if not deps.check then
			deps.install_plugin()
		end
		return true
	end
	if deps.check then
		say(`[xenon] new version: {deps.version} -> {latest}. update: xenon update`)
		return false
	end

	if not deps.bundled then
		say(`[xenon] new version: {deps.version} -> {latest}. this xenon runs from a source folder, update it with:`)
		say("  git pull, then: sh install.sh   (windows: powershell -ExecutionPolicy Bypass -File install.ps1)")
		return false
	end

	-- every manifest on rokit's search path that pins xenon (project ones and the global one)
	local changed = {}
	for _, path in update.manifest_paths(deps.cwd, deps.home) do
		local text = deps.read(path)
		if text then
			local new_text, old = update.rewrite(text, latest)
			if old and new_text ~= text then
				table.insert(changed, { path = path, text = text, new_text = new_text, old = old })
			end
		end
	end
	if #changed == 0 then
		say(`[xenon] new version: {deps.version} -> {latest}, but no rokit.toml here or in your home folder lists xenon.`)
		say(`  install with rokit:  rokit add --global {REPO}`)
		say(`  or download it:      {RELEASES}/latest`)
		return false
	end

	say(`[xenon] updating xenon {deps.version} -> {latest}`)
	for _, item in changed do
		deps.write(item.path, item.new_text)
		say(`  {item.path}: {item.old} -> {latest}`)
	end

	local installed = deps.exec("rokit", { "install" })
	if not installed.ok then
		for _, item in changed do
			deps.write(item.path, item.text) -- put the manifests back, so xenon still runs the old version
		end
		say("[xenon] rokit install failed, nothing changed. see rokit's message above")
		return false
	end

	-- the new xenon installs the plugin it was built with
	local check = deps.exec("xenon", { "version" })
	local now = check.ok and check.stdout and check.stdout:match("xenon%s+(%S+)")
	if now ~= latest then
		say(`[xenon] rokit installed {latest}, but "xenon" here still runs {now or "?"}. another rokit.toml may pin it`)
		return false
	end
	deps.exec("xenon", { "plugin" })

	say(`[xenon] updated to {latest}`)
	for _, item in changed do
		if not item.path:find("/.rokit/", 1, true) and not item.path:find("/.aftman/", 1, true) then
			say(`  commit {item.path} so your team gets {latest} too`)
		end
	end
	say("  restart Roblox Studio (new plugin) and any running xenon serve")
	return true
end

return update
