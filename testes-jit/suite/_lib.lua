-- What the tests of this suite share: local L = dofile "../_lib.lua"
local L = {}

-- a value as text: floats with all digits and a mark, strings quoted, no
-- addresses, a NaN without its sign (cases/nan_sign.lua is about that)
local function show(v)
  local t = type(v)
  if t == "number" then
    if v ~= v then return "nan" end
    return math.type(v) == "float" and ("%.17gf"):format(v) or tostring(v)
  elseif t == "string" then return ("%q"):format(v):gsub("\\\n", "\\n")
  elseif t == "nil" or t == "boolean" then return tostring(v)
  else return t end
end
function L.show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = show(t[i]) end
  return table.concat(t, " ")
end
function L.p(...) print(L.show(...)) end
-- p of what f returns, or of its error
function L.try(f, ...) print(L.show(pcall(f, ...))) end
-- (on Windows an address is 16 digits without 0x)
function L.strip(s) return (tostring(s):gsub("0x%x+", "PTR"):gsub("([:(] ?)" .. ("%x"):rep(16) .. "%f[%X]", "%1PTR")) end

-- case(name, f): f(i) for i = 1 to HOT, so that it gets compiled and compiled
-- again; prints the first result and every later one that is new
L.HOT = 30
function L.case(name, f)
  local seen = {}
  for i = 1, L.HOT do
    local s = L.strip(L.show(pcall(f, i)))
    if not seen[s] then seen[s] = true; print(name, i, s) end
  end
end

-- a generator of numbers of its own
function L.random(seed)
  local s = seed
  return function(n)
    s = (s * 1103515245 + 12345) & 0x7fffffff
    return (s >> 8) % n + 1
  end
end
return L
