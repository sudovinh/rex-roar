-- Entry point for a plain git clone. The plugin lives in lua/rex-roar/ (the layout
-- plugin managers such as Amber expect); this file puts lua/ on package.path so the
-- clone works from any folder, e.g. ~/.config/rex/rex-roar or plugins/rex-roar.
-- Rex reports the chunk source as a bare path; standard Lua prefixes it with "@".
local source = (debug.getinfo(1, "S").source:gsub("^@", ""))
local dir = source:match("^(.+)[/\\]init%.lua$")
if not dir then
  error("rex-roar: can't find its own folder from " .. source, 0)
end
local lua_dir = dir .. "/lua"
local entry = lua_dir .. "/?.lua;" .. lua_dir .. "/?/init.lua;"
if not package.path:find(entry, 1, true) then
  package.path = entry .. package.path
end
return dofile(lua_dir .. "/rex-roar/init.lua")
