-- team mode: two-way script sync between one shared place (team create) and this machine's files.
-- every member runs their own `xenon serve` + plugin, studio replicates the place between them.
-- no ui in here: the plugin injects studio, tests/team_test.luau injects a lune DataModel.
--
-- every script has three states, compared as text (class, hash, disabled, run context):
--   disk (this machine's file), studio (the shared place), base (what both had when they last matched).
--   only studio changed -> file is written / trashed.   only disk changed -> studio is written / removed.
--   both changed -> conflict, nothing is touched until the user chooses.
-- base is kept by the server in .xenon/team.json, so this also works for changes made while disconnected.
--
--   local team = require(script.team)({
--       tree, checksum,
--       scripts = function() -> { Instance }     every script that could be mapped (extra ones are fine)
--       read = function(inst) -> source, disabled, run_context
--       write = function(inst, old_hash?, source) -> boolean   compare-and-swap, false = it changed meanwhile
--       set_props = function(inst, disabled, run_context)
--       record = function(fn)                    runs fn as one undo step
--       root = DataModel, sync_models = function() -> boolean (optional)
--       request = function(method, path, body) -> data | nil, err
--       build_model = function(entry, model_tree), yield
--   })
--   local sync = team.new(place_id)
--   sync:open()            snapshot + base from the server
--   sync:changes(list)     items of GET /changes
--   sync:scan(now)         reads studio
--   sync:plan(now)         -> plan (see team.new_plan), touches nothing
--   sync:run(plan)         does it

local SETTLE = 1.5 -- seconds a studio script must stay the same before it counts (someone is typing)
local GONE = 3 -- seconds a script must stay away from studio before it counts as deleted (moves, undo)
local BATCH_ITEMS = 60
local BATCH_BYTES = 400000

local SCRIPT_CLASSES = { Script = true, LocalScript = true, ModuleScript = true }
local LOCKED = "package or data file: only changed on disk (wally install, git)"

return function(deps)
	local tree = deps.tree
	local checksum = deps.checksum
	local yield = deps.yield or function() end

	local team = { SETTLE = SETTLE, GONE = GONE }
	local Sync = {}
	Sync.__index = Sync

	local function sig(class: string, hash: string, disabled: boolean?, run_context: string?): string
		if class == "ModuleScript" then
			return `{class}|{hash}`
		end
		return `{class}|{hash}|{disabled and "off" or "on"}|{run_context or "Legacy"}`
	end

	local function entry_sig(entry): string?
		if not entry or entry.folder or entry.model then
			return nil
		end
		return sig(entry.class, entry.hash, entry.disabled, entry.run_context)
	end

	-- nil when it is not in the DataModel, or a name can't be part of a key
	local function path_of(inst): { string }?
		local path = {}
		local node = inst
		while node and node ~= deps.root do
			if node.Name:find("/", 1, true) then
				return nil
			end
			table.insert(path, 1, node.Name)
			node = node.Parent
		end
		return node and path or nil
	end

	function team.new_plan()
		return {
			team = true,
			to_disk = {}, -- file is written (new or changed)
			trash = {}, -- file moves to .xenon/trash
			to_studio = {}, -- studio script is written (new or changed), or a model created
			remove = {}, -- studio script goes
			conflicts = {}, -- waits for a choice
			skip = {}, -- can't be synced, with a reason
			studio_only = 0, -- scripts inside models / ui, not on disk
			waiting = false, -- something differs but is still changing
		}
	end

	function team.new(place_id: number)
		return setmetatable({
			place = place_id,
			disk = {}, -- key -> entry
			studio = {}, -- key -> { key, path, class, source, hash, sig, inst, since, gone? }
			base = {}, -- key -> sig, or "model" for a model that was in studio once
			base_changes = {}, -- key -> sig | false, not saved yet
			roots = {}, -- key -> true
			double = {}, -- key -> true: two scripts with the same path in studio
			held = {}, -- key -> { pair, reason }: conflict waiting for the user
			refused = {}, -- key -> { pair, reason, push }: tried, not possible until one side changes
			choice = {}, -- key -> { pair, side = "disk" | "studio" }
			live = false, -- false until the plan made on connect is done or cancelled
			first = false, -- this folder was never synced with this place
			version = 0,
		}, Sync)
	end

	local function pair_of(d: string?, s: string?): string
		return `{d or "-"} / {s or "-"}`
	end

	function Sync:set_base(key: string, value: string?)
		if self.base[key] ~= value then
			self.base[key] = value
			self.base_changes[key] = value or false
		end
	end

	-- connect, or the server restarted
	function Sync:open()
		local opened, err = deps.request("POST", "/team", { place = self.place, open = true })
		if not opened then
			return nil, err
		end
		local snapshot, snapshot_err = deps.request("GET", "/snapshot")
		if not snapshot then
			return nil, snapshot_err
		end
		self.base = opened.base or {}
		self.base_changes = {}
		self.first = next(self.base) == nil
		self.disk, self.studio, self.roots = {}, {}, {}
		self.held, self.refused, self.choice = {}, {}, {}
		self.live = false
		for _, entry in snapshot.entries do
			self.disk[entry.key] = entry
		end
		for _, root in snapshot.roots do
			self.roots[table.concat(root, "/")] = true
		end
		self.version = snapshot.version
		return snapshot
	end

	function Sync:changes(list)
		for _, change in list do
			self.disk[change.entry.key] = if change.kind == "remove" then nil else change.entry
		end
	end

	function Sync:under_root(path: { string }): boolean
		local key = ""
		for i, name in path do
			key = i == 1 and name or `{key}/{name}`
			if self.roots[key] then
				return true
			end
		end
		return false
	end

	function Sync:scan(now: number)
		local first_scan = next(self.studio) == nil
		local fresh, double = {}, {}
		for i, inst in deps.scripts() do
			if i % 200 == 0 then
				yield()
			end
			local path = SCRIPT_CLASSES[inst.ClassName] and path_of(inst)
			if not path or not self:under_root(path) then
				continue
			end
			local key = table.concat(path, "/")
			if fresh[key] then
				double[key] = double[key] or fresh[key].inst ~= inst
				continue
			end
			local source, disabled, run_context = deps.read(inst)
			local old = self.studio[key]
			local hash = old and old.source == source and old.hash or checksum(source)
			local item = {
				key = key,
				path = path,
				class = inst.ClassName,
				inst = inst,
				source = source,
				hash = hash,
				disabled = disabled,
				run_context = run_context,
				sig = sig(inst.ClassName, hash, disabled, run_context),
				since = first_scan and -math.huge or now,
			}
			if old and old.sig == item.sig and not old.gone then
				item.since = old.since
			end
			fresh[key] = item
		end
		for key, old in self.studio do
			if not fresh[key] then
				old.gone = old.gone or now
				if now - old.gone < GONE then
					fresh[key] = old
				end
			end
		end
		self.studio = fresh
		self.double = double
	end

	-- where a studio-only script may become a file: every parent up to something on disk is a plain Folder
	-- (or a script that becomes a file too). nil = it lives in a model / ui / package and stays in studio
	function Sync:place_new(item, new_keys): boolean
		local missing = false
		for i = #item.path - 1, 1, -1 do
			local key = table.concat(item.path, "/", 1, i)
			local entry = self.disk[key]
			if item.path[i] == "_Index" or (entry and (entry.model or entry.locked)) then
				return false
			elseif entry or self.roots[key] or new_keys[key] then
				item.folder_parents = missing or nil
				return true
			end
			local inst = tree.find(table.move(item.path, 1, i, 1, {}))
			if not inst or inst.ClassName ~= "Folder" then
				return false
			end
			missing = true
		end
		return false
	end

	function Sync:plan(now: number)
		local live = self.live
		local plan = team.new_plan()
		local keys = {}
		for _, map in { self.disk, self.studio, self.base } do
			for key in map do
				keys[key] = true
			end
		end

		local new_items = {}
		for key in keys do
			local entry, item, base = self.disk[key], self.studio[key], self.base[key]

			if entry and entry.model then
				self:plan_model(plan, entry, base, live)
				continue
			elseif base == "model" then
				self:set_base(key, nil)
				continue
			end

			local d, s = entry_sig(entry), item and item.sig or nil
			if item and (item.gone or now - item.since < SETTLE) then
				if d ~= s or item.gone then
					plan.waiting = true
					continue
				end
			end
			if self.double[key] then
				if d then
					table.insert(plan.skip, { key = key, path = item.path, reason = "two scripts with this name in Studio" })
				end
				continue
			end
			if d == s then
				self:set_base(key, d)
				self.held[key], self.refused[key], self.choice[key] = nil, nil, nil
				continue
			end

			local pair = pair_of(d, s)
			local action = {
				key = key,
				path = (item or entry or { path = string.split(key, "/") }).path,
				class = (item or entry).class,
				pair = pair,
				entry = d and entry or nil,
				item = item,
				exists = d ~= nil,
				instance = item and item.inst,
			}
			local locked = d ~= nil and entry.locked

			local choice = self.choice[key]
			if choice and choice.pair == pair then
				action.chosen = true
				if choice.side == "disk" then
					table.insert(d and plan.to_studio or plan.remove, action)
				elseif locked then
					self.refused[key] = { pair = pair, reason = LOCKED }
					self.choice[key], self.held[key] = nil, nil
				elseif s and not d then
					table.insert(new_items, action)
				else
					table.insert(s and plan.to_disk or plan.trash, action)
				end
				continue
			end
			self.choice[key] = nil

			local refused = self.refused[key]
			if refused and refused.pair == pair then
				action.reason = refused.reason
				table.insert(plan.skip, action)
				continue
			end
			self.refused[key] = nil

			local only_studio = d == base -- the file is still what we last synced (or never existed)
			local only_disk = s == base

			local held = self.held[key]
			if held then
				-- a side that went back to the synced version ends the conflict, otherwise the user chooses
				if held.pair == pair or not (base and ((only_studio and s) or (only_disk and d))) then
					held.pair = pair
					action.reason = held.reason
					table.insert(plan.conflicts, action)
					continue
				end
				self.held[key] = nil
			end

			local reason = nil
			if only_studio and locked then
				action.reason = LOCKED
				table.insert(plan.skip, action)
			elseif only_studio and not d then
				table.insert(new_items, action)
			elseif only_studio then
				table.insert(s and plan.to_disk or plan.trash, action)
			elseif only_disk and d and (base or live or not self.first) then
				table.insert(plan.to_studio, action)
			elseif only_disk and d then
				reason = "only on this computer: new file, or deleted by the team?"
			elseif only_disk and live then
				table.insert(plan.remove, action)
			elseif only_disk then
				reason = "file was deleted while not connected"
			elseif not base and self.first and not live then
				-- first time with this place: the shared place is the truth (the old file is backed up)
				if locked then
					action.reason = LOCKED
					table.insert(plan.skip, action)
				else
					table.insert(plan.to_disk, action)
				end
			elseif not d then
				reason = "file deleted, but edited in Studio"
			elseif not s then
				reason = "deleted in Studio, but the file was edited"
			else
				reason = "edited in Studio and on disk"
			end
			if reason then
				self.held[key] = { pair = pair, reason = reason }
				action.reason = reason
				table.insert(plan.conflicts, action)
			end
		end

		-- new files, parents first
		table.sort(new_items, function(a, b)
			return #a.path < #b.path
		end)
		local new_keys, with_children = {}, {}
		for _, action in new_items do
			if self:place_new(action, new_keys) then
				new_keys[action.key] = true
				with_children[table.concat(action.path, "/", 1, #action.path - 1)] = true
				table.insert(plan.to_disk, action)
			elseif action.chosen or self.base[action.key] then
				self.choice[action.key] = nil
				action.reason = "its parent is not a folder on disk (it is inside a model or UI)"
				table.insert(plan.skip, action)
			else
				plan.studio_only += 1
			end
		end
		for _, action in plan.to_disk do
			action.has_children = with_children[action.key]
		end
		for _, name in { "to_disk", "trash", "to_studio", "remove", "conflicts", "skip" } do
			table.sort(plan[name], function(a, b)
				return a.key < b.key
			end)
		end
		return plan
	end

	-- models are created once, never replaced or removed. one that was in studio before stays deleted
	function Sync:plan_model(plan, entry, base, live: boolean)
		if deps.sync_models and not deps.sync_models() then
			return
		end
		local key = entry.key
		if tree.find(entry.path) then
			self:set_base(key, "model")
			self.held[key], self.choice[key] = nil, nil
			return
		elseif base then
			return
		end
		local action = { key = key, path = entry.path, class = entry.class, entry = entry, model = true, exists = true, pair = "model" }
		local choice, held, refused = self.choice[key], self.held[key], self.refused[key]
		if refused then
			action.reason = refused.reason
			table.insert(plan.skip, action)
		elseif choice and choice.side == "studio" then
			self:set_base(key, "model")
			self.held[key], self.choice[key] = nil, nil
		elseif choice or (not held and (live or not self.first)) then
			table.insert(plan.to_studio, action)
		else
			action.reason = "model only on this computer: new file, or deleted by the team?"
			self.held[key] = { pair = "model", reason = action.reason }
			table.insert(plan.conflicts, action)
		end
	end

	-- the user picked a side for these conflict rows
	function Sync:choose(actions, side: string)
		for _, action in actions do
			self.choice[action.key] = { pair = action.pair, side = side }
		end
	end

	-- the user cancelled a review: every change in it becomes a row to choose from
	function Sync:hold(plan)
		self.live = true
		for _, list in { plan.to_disk, plan.trash, plan.to_studio, plan.remove } do
			for _, action in list do
				self.held[action.key] = { pair = action.pair, reason = "skipped" }
			end
		end
	end

	-- only what the user saw in `shown`, as long as it is still the same change
	function team.limit(plan, shown)
		local seen = {}
		for _, name in { "to_disk", "trash", "to_studio", "remove" } do
			for _, action in shown[name] do
				seen[action.key] = action.pair
			end
		end
		for _, name in { "to_disk", "trash", "to_studio", "remove" } do
			local kept = {}
			for _, action in plan[name] do
				if seen[action.key] == action.pair then
					table.insert(kept, action)
				end
			end
			plan[name] = kept
		end
		return plan
	end

	function team.count(plan): number
		return #plan.to_disk + #plan.trash + #plan.to_studio + #plan.remove
	end

	-- does this plan wait for the user? limits = { changes, deletes, auto_accept, auto_apply }
	function Sync:needs_review(plan, limits): boolean
		if #plan.trash > limits.deletes then
			return true -- many files disappearing is always asked, also with auto-accept
		end
		if limits.auto_accept then
			return false
		end
		if self.first and not self.live and team.count(plan) > 0 then
			return true
		end
		local into_studio = #plan.to_studio + #plan.remove
		return into_studio > limits.changes or (into_studio > 0 and not limits.auto_apply)
	end

	-- running ------------------------------

	function Sync:refuse(action, reason: string, push: boolean?)
		self.refused[action.key] = { pair = action.pair, reason = reason, push = push }
		self.held[action.key], self.choice[action.key] = nil, nil
	end

	function Sync:done(key: string, base: string?)
		self.base[key] = base
		self.held[key], self.choice[key], self.refused[key] = nil, nil, nil
	end

	-- files: sent in batches, each one names the file version it was planned against
	function Sync:run_files(plan, counts)
		local queue = {}
		for _, action in plan.trash do
			table.insert(queue, { action = action, trash = true, size = 100 })
		end
		local writes = table.clone(plan.to_disk)
		table.sort(writes, function(a, b)
			return #a.path < #b.path
		end)
		for _, action in writes do
			if utf8.len(action.item.source) then
				table.insert(queue, { action = action, size = #action.item.source })
			else
				self:refuse(action, "not valid UTF-8 text")
			end
		end

		local i = 1
		while i <= #queue do
			local body = { place = self.place, trash = {}, write = {} }
			local sent, bytes = {}, 0
			while i <= #queue and #sent < BATCH_ITEMS and (bytes == 0 or bytes + queue[i].size <= BATCH_BYTES) do
				local action = queue[i].action
				local item = action.item
				local expect = action.entry and action.entry.hash
				bytes += queue[i].size
				if queue[i].trash then
					table.insert(body.trash, { key = action.key, expect = expect })
				else
					table.insert(body.write, {
						key = action.key,
						path = action.path,
						class = item.class,
						source = item.source,
						hash = item.hash,
						disabled = item.disabled,
						run_context = item.run_context,
						sig = item.sig,
						expect = expect,
						has_children = action.has_children,
						folder_parents = action.folder_parents,
					})
				end
				table.insert(sent, action)
				i += 1
			end
			local result, err = deps.request("POST", "/team", body)
			if not result then
				return false, err
			end
			for _, action in sent do
				if result.written[action.key] then
					counts.written += 1
					self:done(action.key, action.item.sig)
				elseif result.trashed[action.key] then
					counts.trashed += 1
					self.disk[action.key] = nil
					self:done(action.key, nil)
				elseif result.refused[action.key] then
					self:refuse(action, result.refused[action.key])
				end -- else: the file changed a moment ago, planned again next time
			end
		end
		return true
	end

	-- the studio side is still what the plan saw
	local function same(inst, item): boolean
		if inst.ClassName ~= item.class then
			return false
		end
		local source, disabled, run_context = deps.read(inst)
		return sig(inst.ClassName, checksum(source), disabled, run_context) == item.sig
	end

	function Sync:write_studio(action, source: string): boolean
		local entry, item = action.entry, action.item
		local inst = tree.find(action.path)
		if item then
			if not inst or not same(inst, item) then
				return false -- changed a moment ago
			end
			if inst.ClassName ~= entry.class then
				inst = tree.swap(inst, entry.class) -- a new, empty script: always gets its source below
				item = nil
			end
		else
			if inst and SCRIPT_CLASSES[inst.ClassName] then
				return false -- someone just made it
			end
			-- containers with their own class (init.meta.json) come before the script
			for i = 2, #action.path - 1 do
				local parent = self.disk[table.concat(action.path, "/", 1, i)]
				if parent and parent.folder and not tree.find(parent.path) then
					tree.ensure(parent.path, parent.class)
				end
			end
			inst = tree.ensure(action.path, entry.class)
			if inst.ClassName ~= entry.class then
				self:refuse(action, `Studio has a {inst.ClassName} with this name`, true)
				return false
			end
		end

		if not (item and item.hash == entry.hash) and not deps.write(inst, item and item.hash or nil, source) then
			return false
		end
		deps.set_props(inst, entry.disabled, entry.run_context or "Legacy")
		local now_source, disabled, run_context = deps.read(inst)
		local want = entry_sig(entry)
		if sig(inst.ClassName, checksum(now_source), disabled, run_context) ~= want then
			self:refuse(action, "Studio did not take the change", true)
			return false
		end
		self:done(action.key, nil)
		self:set_base(action.key, want)
		return true
	end

	function Sync:remove_studio(action): boolean
		local inst = tree.find(action.path)
		if not inst or not same(inst, action.item) then
			return false
		end
		if #inst:GetChildren() > 0 then
			tree.swap(inst, "Folder") -- only the script goes, what is inside stays
		else
			inst.Parent = nil -- inside the recording, ctrl+z brings it back
		end
		self:done(action.key, nil)
		self.base_changes[action.key] = false
		return true
	end

	function Sync:run_studio(plan, counts)
		if #plan.to_studio + #plan.remove == 0 then
			return true
		end

		-- a studio version the user gave up in a conflict is kept in the trash folder
		local backup = {}
		for _, list in { plan.to_studio, plan.remove } do
			for _, action in list do
				if action.chosen and action.item and utf8.len(action.item.source) then
					table.insert(backup, { key = action.key, class = action.item.class, source = action.item.source })
				end
			end
		end
		for _, item in backup do
			local ok, err = deps.request("POST", "/team", { place = self.place, backup = { item } })
			if not ok then
				return false, err
			end
		end

		-- read the files now: one that changed since the plan waits for the next round
		local keys, sources = {}, {}
		for _, list in { plan.to_studio, plan.remove } do
			for _, action in list do
				table.insert(keys, action.key)
			end
		end
		for i = 1, #keys, BATCH_ITEMS do
			local result, err = deps.request("POST", "/sources", { keys = table.move(keys, i, math.min(i + BATCH_ITEMS - 1, #keys), 1, {}) })
			if not result then
				return false, err
			end
			for key, value in result do
				sources[key] = value
			end
		end

		table.sort(plan.to_studio, function(a, b)
			return #a.path < #b.path
		end)
		table.sort(plan.remove, function(a, b)
			return #a.path > #b.path
		end)
		deps.record(function()
			for _, action in plan.remove do
				-- true = a folder with that name, the script itself is gone
				if (sources[action.key] == nil or sources[action.key] == true) and self:remove_studio(action) then
					counts.removed += 1
				end
			end
			for _, action in plan.to_studio do
				local source = sources[action.key]
				if action.model then
					if type(source) == "table" then
						deps.build_model(action.entry, source)
						if tree.find(action.path) then
							self:done(action.key, nil)
							self:set_base(action.key, "model")
							counts.sent += 1
						else
							self:refuse(action, "the model could not be created", true)
						end
					end
				elseif type(source) == "string" and checksum(source) == action.entry.hash and self:write_studio(action, source) then
					counts.sent += 1
				end
			end
		end)
		return true
	end

	-- does the plan. false, err when the server stopped answering (what was done stays done)
	function Sync:run(plan)
		local counts = { written = 0, trashed = 0, sent = 0, removed = 0 }
		local ok, err = self:run_files(plan, counts)
		if ok then
			ok, err = self:run_studio(plan, counts)
		end
		if ok then
			ok, err = self:save()
		end
		self.live = self.live or ok
		return ok, err, counts
	end

	function Sync:save()
		if next(self.base_changes) == nil then
			return true
		end
		local result, err = deps.request("POST", "/team", { place = self.place, base = self.base_changes })
		if not result then
			return false, err
		end
		self.base_changes = {}
		return true
	end

	-- scripts where studio does not have this machine's file, for `xenon status`
	-- the actions where studio and disk stay different
	function Sync:behind(plan)
		local behind = table.clone(plan.conflicts)
		for _, action in plan.skip do
			local refused = self.refused[action.key]
			if refused and refused.push then
				table.insert(behind, action)
			end
		end
		return behind
	end

	return team
end
