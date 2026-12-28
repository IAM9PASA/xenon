-- writes the plugin (src/plugin_model.luau) as Xenon.rbxm and installs it into studio's Plugins folder.
--   xenon build    from a source checkout (also writes Xenon.rbxm in the xenon folder)
--   xenon plugin   from anywhere, the release exe uses the copy baked into it

local fs = require("@lune/fs")
local process = require("@lune/process")

local plugin_model = require("./plugin_model")

local function plugins_folder(): string
	-- windows: %LOCALAPPDATA%\Roblox\Plugins, mac: ~/Documents/Roblox/Plugins
	if process.env.LOCALAPPDATA then
		return process.env.LOCALAPPDATA .. "/Roblox/Plugins"
	elseif process.env.HOME then
		return process.env.HOME .. "/Documents/Roblox/Plugins"
	end
	error("can't find the Roblox Plugins folder (no LOCALAPPDATA or HOME)")
end

return function(write_local: boolean?)
	local plugins_dir = plugins_folder()
	if not fs.isDir(plugins_dir) then
		fs.writeDir(plugins_dir)
	end

	local model = plugin_model()
	if write_local then
		fs.writeFile("Xenon.rbxm", model)
	end
	fs.writeFile(plugins_dir .. "/Xenon.rbxm", model)
	print(`[xenon] installed the studio plugin ({#model} bytes) -> {plugins_dir}/Xenon.rbxm`)
	print("[xenon] restart studio (or reload plugins) to load it")
end
