-- sourcemap.json for luau-lsp (same format as `rojo sourcemap`), built from the same mapping as `xenon serve`:
--   { name, className, filePaths?, children? }  starting at the DataModel node
-- default: only scripts and the containers above them; include_non_scripts keeps every instance.

local fs = require("@lune/fs")
local serde = require("@lune/serde")

local mapping = require("./mapping")

local SCRIPT_CLASSES = { Script = true, LocalScript = true, ModuleScript = true }

local sourcemap = {}

-- path relative to the project folder, forward slashes (what luau-lsp expects)
local function relative(file: string, base_dir: string): string
	file = file:gsub("\\", "/")
	local base = (base_dir:gsub("\\", "/"):gsub("/+$", ""))
	if base ~= "." and base ~= "" and file:sub(1, #base + 1) == base .. "/" then
		file = file:sub(#base + 2)
	elseif base == "." and file:sub(1, 2) == "./" then
		file = file:sub(3)
	end
	return file
end

-- class of each project tree node: $className, else the service name for DataModel children, else Folder
local function project_classes(tree)
	local classes = {}
	local function walk(node, path, depth)
		for key, child in node do
			if type(child) == "table" and key:sub(1, 1) ~= "$" then
				local child_path = path == "" and key or (path .. "/" .. key)
				classes[child_path] = child["$className"] or (depth == 1 and key or "Folder")
				walk(child, child_path, depth + 1)
			end
		end
	end
	walk(tree, "", 1)
	return classes
end

-- project_file: path to default.project.json. cache: reuse between calls (--watch)
function sourcemap.build(project_file: string, include_non_scripts: boolean?, cache)
	local project = mapping.load_project(project_file)
	local tree = serde.decode("json", fs.readFile(project_file)).tree
	local classes = project_classes(tree)

	local root = {
		name = project.name,
		className = tree["$className"] or "DataModel",
		filePaths = { relative(project_file, project.base_dir) },
		children = {},
	}
	local nodes = { [""] = root }

	local function node_at(path: { string })
		local key = ""
		local parent = root
		for i, name in path do
			key = i == 1 and name or (key .. "/" .. name)
			local node = nodes[key]
			if not node then
				node = { name = name, className = classes[key] or "Folder", children = {} }
				nodes[key] = node
				table.insert(parent.children, node)
			end
			parent = node
		end
		return parent
	end

	-- project tree nodes first (services and named folders), then everything on disk under them
	for key in classes do
		node_at(key:split("/"))
	end
	for _, entry in mapping.snapshot(project, cache or {}) do
		local node = node_at(entry.path)
		node.className = entry.class
		if entry.file then
			node.filePaths = { relative(entry.file, project.base_dir) }
		end
	end

	-- drop branches without scripts (unless asked), sort children, leave out empty fields
	local function finish(node): boolean
		local kept = {}
		for _, child in node.children do
			if finish(child) then
				table.insert(kept, child)
			end
		end
		table.sort(kept, function(a, b)
			return a.name < b.name
		end)
		node.children = #kept > 0 and kept or nil
		return include_non_scripts == true or SCRIPT_CLASSES[node.className] ~= nil or node.children ~= nil
	end
	finish(root)
	return root
end

function sourcemap.encode(root): string
	return serde.encode("json", root)
end

return sourcemap
