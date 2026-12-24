-- strip.lua FILE: runs FILE without its debug information (fuzz.sh and run.sh --strip)
local f = assert(loadfile(arg[1]))
arg[0] = table.remove(arg, 1)
return load(string.dump(f, true))(...)
