-- Random loops over tables whose keys are of every type: objects, long and
-- short strings, booleans, floats, integers; read, stored, removed, with
-- collections and metatables in between.
-- lua fuzzgen_objkeys.lua SEED > prog.lua
local seed = math.tointeger(arg[1]) or 1
local _, R = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local out = {}
local function p (...) out[#out + 1] = string.format(...) end
local function pick (...) return (select(R(select('#', ...)), ...)) end

p("collectgarbage(%q)", pick("incremental", "generational"))
p("local ks, id = {}, 0")
p("local function key (i)")
p("  local r = (i * %d + %d) %% 8", R(7), R(0, 7))
p("  if r < %d then return {i}", R(2, 5))
p("  elseif r == 5 then return function () return i end")
p("  elseif r == 6 then return %s",
  pick("'k' .. i", "('long'):rep(12) .. i", "i + 0.5", "i * 1000", "i % 2 == 0"))
p("  else return %s end", pick("print", "io.stdout", "{}", "('x'):rep(50)"))
p("end")
local n = pick(3, 8, 20, 60)
p("for i = 1, %d do ks[i] = key(i) end", n)
p("local T = {}")
p("for i = 1, 3 do T[i] = {} end")
p("local sum, hits = 0, 0")
for f = 1, R(2, 4) do
  p("local function f%d (t, u, n)", f)
  p("  local s = 0")
  p("  for i = 1, n do")
  p("    local k = ks[%s]", pick("i % #ks + 1", "(i * 7) % #ks + 1"))
  for _ = 1, R(1, 5) do
    local t = pick("t", "u")
    p("    %s", pick(
      t .. "[k] = i",
      t .. "[k] = " .. pick("u", "t") .. "[k]",
      t .. "[k] = (" .. t .. "[k] or 0) + 1",
      "if not " .. t .. "[k] then " .. t .. "[k] = i; s = s + 1 end",
      "if i % " .. R(2, 9) .. " == 0 then " .. t .. "[k] = nil end",
      "s = s + (" .. t .. "[k] or 3)",
      "if i % " .. R(20, 50) .. " == 0 then t = {} end",
      "if i % " .. R(9, 30) .. " == 0 then ks[i % #ks + 1] = key(i) end"))
  end
  p("  end")
  p("  return s")
  p("end")
  p("for r = 1, %d do", pick(20, 60, 150))
  p("  sum = (sum * 3 + f%d(T[r %% 3 + 1], T[r %% 2 + 1], %d)) %% 1000003",
    f, pick(10, 40, 100))
  if R(3) == 1 then p("  if r %% 9 == 0 then collectgarbage('step') end") end
  if R(4) == 1 then
    p("  if r == %d then setmetatable(T[1], {__index = function () "
      .. "return 2 end}) end", R(15))
  end
  if R(4) == 1 then
    p("  if r == %d then setmetatable(T[2], {__newindex = function (t, k, v) "
      .. "hits = hits + 1; rawset(t, k, v) end}) end", R(15))
  end
  if R(4) == 1 then p("  if r %% 5 == 0 then T[3] = {} end") end
  p("end")
  p("print(%d, sum, hits)", f)
end
p("for i = 1, 3 do")
p("  local c, s = 0, 0")
p("  for k, v in pairs(T[i]) do c = c + 1; s = s + v; "
  .. "assert(rawget(T[i], k) == v) end")
p("  print(i, c, s)")
p("end")
print(table.concat(out, "\n"))
