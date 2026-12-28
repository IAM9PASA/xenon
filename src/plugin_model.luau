-- packs the plugin (plugin/xenon_plugin.luau + checksum + diff + tree modules) into .rbxm bytes.
-- launch: only from `xenon studio`. { port } goes in as a "launch" module, that copy of the plugin
-- then connects by itself to that port and never saves settings

local roblox = require("@lune/roblox")

local assets = require("./assets")

return function(launch: { port: number }?): buffer | string
	local sources = assets.plugin()

	local plugin_script = roblox.Instance.new("Script")
	plugin_script.Name = "Xenon"
	plugin_script.Source = sources.main

	local modules = { checksum = sources.checksum, diff = sources.diff, tree = sources.tree }
	if launch then
		modules.launch = `return \{ port = {launch.port} \}`
	end
	for name, source in modules do
		local module = roblox.Instance.new("ModuleScript")
		module.Name = name
		module.Source = source
		module.Parent = plugin_script
	end

	return roblox.serializeModel({ plugin_script })
end
