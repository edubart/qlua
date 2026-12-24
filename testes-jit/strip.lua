-- strip.lua FILE: runs FILE without its debug information (fuzz.sh and run.sh --strip).
-- Then every variable is a "(temporary)", whose value may be an older one once it is
-- dead (JIT_REPORT.md): 'debug.getlocal' does not show it
local f = assert(loadfile(arg[1]))
local get = debug.getlocal
debug.getlocal = function (a, b, ...)
  local name, v
  if type(a) == "number" and a > 0 then name, v = get(a + 1, b)
  else name, v = get(a, b, ...) end
  return name, name ~= "(temporary)" and v or nil
end
arg[0] = table.remove(arg, 1)
return load(string.dump(f, true))(...)
