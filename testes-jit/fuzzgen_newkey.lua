-- Random loops that store new keys (integers near and far from the array part, names,
-- objects) in tables whose fields or items the loop reads before and after.
-- lua fuzzgen_newkey.lua SEED > prog.lua
local seed = math.tointeger(arg[1]) or 1
local _, R = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local out = {}
local function p (...) out[#out + 1] = string.format(...) end
local function pick (...) return (select(R(select('#', ...)), ...)) end

local F = {}   -- names of fields, other nodes in each program
for i = 1, 4 do F[i] = pick("a", "k", "node", "x_") .. seed % 977 * i end
local function field () return F[R(#F)] end
local function key ()
  return pick("i", "i * " .. R(2, 13), "(i << " .. R(9, 40) .. ") + 1", "-i", "i + " .. R(3, 60),
              "names[i]", "names[i]", "objs[i]", "keys[i]", "keys[i]", "n - i + 1")
end
local function val () return pick("i", "i * 0.5", "x", "s", "true", "names[i]", "t", "nil") end
p("local names, objs, keys = {}, {}, {}")
p("for i = 1, 200 do names[i] = 'n' .. i * %d; objs[i] = {} end", R(1, 9))
p("for i = 1, 200 do keys[i] = i %% %d == 0 and names[i] or i * %d end", R(2, 40), R(1, 11))
p("local function new (r)")
p("  local t = {%s = 1, %s = 2.5}", F[1], F[2])
p("  for i = 1, r %% %d do t['y' .. i] = i end", R(1, 20))
p("  t.%s = 3; t.%s = 4.5", F[3], F[4])
p("  for i = 1, r %% %d do t[i] = i * 0.5 end", pick(1, 3, 40, 70))
p("  for i = 1, r %% %d do t[i + 1000] = i end", pick(1, 1, 12))
p("  return t")
p("end")
p("local num = function (v) return type(v) == 'number' and v or v and 1 or 0 end")
for f = 1, R(1, 3) do
  p("local function f%d (t, u, n)", f)
  p("  local s, x = 0, 0.5")
  p("  for i = 1, n do")
  for _ = 1, R(2, 6) do
    local t, k = pick("t", "t", "u"), key()
    p("    %s", pick(
      t .. "[" .. k .. "] = " .. val(),
      t .. "[" .. k .. "] = " .. val(),
      "x = i * 0.5; " .. t .. "[" .. k .. "] = x; s = s + #names; s = s + num(" .. t .. "[" .. k .. "])",
      "s = s + t." .. field() .. " + u." .. field(),
      "s = s + t." .. field(),
      t .. "." .. field() .. " = " .. pick("i", "i * 0.5"),
      "if not " .. t .. "[" .. k .. "] then " .. t .. "[" .. k .. "] = i; s = s + 1 end",
      "s = s + num(" .. t .. "[" .. k .. "])",
      "s = s + #u % 1"))
  end
  p("    s = s %% 1000003")
  p("  end")
  p("  return s")
  p("end")
  p("do local sum = 0")
  p("  for r = 1, %d do", pick(20, 60, 200))
  p("    local t = new(r)")
  if R(4) == 1 then
    p("    if r > %d then setmetatable(t, {__newindex = function (t, k, v) rawset(t, k, i) end}) end", R(30))
  end
  p("    sum = (sum * 3 + f%d(t, %s, %d)) %% 1000003", f, pick("t", "new(r + 1)", "new(0)"), pick(5, 20, 60))
  p("    for k, v in next, t do sum = (sum + num(v) + (type(k) == 'number' and k %% 997 or 1)) %% 1000003 end")
  p("  end")
  p("  print(%d, sum)", f)
  p("end")
end
print(table.concat(out, "\n"))
