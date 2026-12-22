std = "lua51"
max_line_length = 100
-- CI installs Lua and rocks inside the checkout.
exclude_files = { ".lua/**", ".luarocks/**", ".install/**", ".build/**", ".flox/**", "app/**" }

files["spec"] = { std = "+busted" }

-- Only these files may use the Rex runtime.
files["lua/rex-roar/init.lua"] = { read_globals = { "rex" } }
files["lua/rex-roar/feed.lua"] = { read_globals = { "rex" } }
files["lua/rex-roar/list.lua"] = { read_globals = { "rex" } }
files["spec/init_spec.lua"] = { globals = { "rex" } }
