-- strip.lua FILE: runs FILE without its debug information.  Names of variables keep
-- their slots alive for tier 2 ('liveness' in ljit_r_tr.c) and hide mistakes there.
-- debug.getlocal does not give the values of slots without a name (JIT_REPORT.md).
local getlocal, running = debug.getlocal, coroutine.running
function debug.getlocal (a, b, c)
  local n, v
  if type(a) == "number" then n, v = getlocal(a + 1, b)
  elseif a == running() then n, v = getlocal(a, b + 1, c)
  else n, v = getlocal(a, b, c) end
  if n == "(temporary)" then v = nil end
  return n, v
end
local f = assert(loadfile(arg[1]))
arg[0] = table.remove(arg, 1)
return load(string.dump(f, true))(...)
