-- testes-jit/fuzzgen_items.lua SEED [NSTMTS] > prog.lua
-- Nests of counted loops over arrays of floats ('items' and the facts of
-- tables, ljit_r_tr.c): reads and stores by the loop's index, straight,
-- through copies, upvalues and inlined functions, by it plus a constant and
-- as a float, by keys that change ('walk'), next to fields; and all
-- that ends what a region knows of an array: another type stored (also by
-- another name), a hole, a shorter or a longer array, tables swapped, calls
-- and metamethods that change them.  Some of it comes only in later calls,
-- after the code was compiled.  Prints the result of each call and the
-- arrays after it.  No '#' nor table.insert when there may be holes (NH).
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local NST = (tonumber(arg[2]) or 40) // 8
local R = math.random
local function pick (t) return t[R(#t)] end
local NH = R(3) > 1  -- no holes in this program
local TAB = {"a", "a", "a", "b", "b", "c", "u1", "u2"}
local depth, idx = 0, {}

local function key ()
  local r = R(20)
  if r > 16 then  -- the index and values that the loop may change
    local i, v = pick(idx), pick{"k", "k", "o.z", "k * 2", "k * n", "d", "d"}
    if r == 17 then return i .. " - " .. v end
    return pick{i .. " + " .. v, v .. " + " .. i, i .. " + " .. v .. pick{" - 1", " - k", " + 1", " - o.z"}}
  end
  if r <= 2 then return pick{"1", "n", "k", "k + 1"} end
  if r <= 5 then return pick(idx) .. pick{" + 1", " - 1", " + 1", " - 1", " + 2", " - 128", " + 127"} end
  if r == 6 then return pick{idx[#idx] .. " * 1.0", idx[#idx] .. " / 2", "k / 1 + 1", "n / 2"} end
  return R(5) == 1 and pick(idx) or idx[#idx]
end
local function item ()
  local t, k = pick(TAB), key()
  return R(5) == 1 and "get(" .. t .. ", " .. k .. ")" or t .. "[" .. k .. "]"
end
local function val ()
  local r = R(7)
  if r <= 3 then return item() end
  return r == 4 and "s" or r == 5 and "0.5" or r == 6 and "o." .. pick{"x", "y"}
         or "(" .. item() .. " * " .. item() .. ")"
end
local function odd () return pick{"1", "'2'", "i", "7.5", NH and "0" or "nil"} end
local function store (v)
  local t, k = pick(TAB), key()
  if R(5) == 1 then return "put(" .. t .. ", " .. k .. ", " .. v .. ")" end
  return t .. "[" .. k .. "] = " .. v
end
-- a table read and written by keys that change: 'j', the same plus a constant
local function walk ()
  local s = "local c, j = " .. pick{"a", "b", "u1", "a"} .. ", " .. pick(idx) .. pick{"", "", " - 1", " / 2"} .. "; local h = j; "
  local loop = R(3) == 1
  if loop then s = s .. "local q = 0; while q < 4 do q = q + 1; " end
  local function k () return "[" .. pick{"j", "j", "j + 1", "j + 1", "j - 1", "h", "h + 1"} .. "]" end
  for _ = 1, 1 + R(4) do
    local t, x, y = pick{"c", "c", "a", "b"}, k(), k()
    s = s .. pick{t .. x .. " = " .. t .. x .. " + s", t .. x .. ", " .. t .. y .. " = " .. t .. y .. ", " .. t .. x,
      "s = s + " .. t .. x .. " * " .. t .. y, t .. x .. " = " .. pick{"i", "s", "0.5", "7", t .. y, NH and "'3'" or "nil"},
      "j = j " .. pick{"+ 1", "- 1", "+ k"}, "h = j" .. pick{"", " + 1", " - 1"}, "h = h + 1", "s = s + h",
      "c = " .. pick{"a", "b"}, "if j > 5 then j = 1 end", "assert(" .. t .. x .. ")",
      "s = s + assert(j + 1, s)", "s = s + math.sin(h) * " .. t .. x, "j = floor(j + 0.5)", "j = j << 1 & 7",
      "h = assert(" .. pick{"j", "j + 1"} .. ") >> 1", t .. x .. " = " .. t .. x .. " * 0.5"} .. "; "
  end
  return loop and s .. "j = j + 1 end" or s
end
local block
local function stmt ()
  if R(5) == 1 then return walk() end
  local r = R(20)
  if r <= 6 then return "s = s + " .. val() end
  if r <= 9 then return store(pick{"s * 0.5", "s", val() .. " * 0.25", "2.5"}) end
  if r == 10 then return "o." .. pick{"x", "y"} .. " = " .. pick{"s", val()} end
  if r == 11 then return "local c = " .. pick{"a", "b", "u1"} .. "; s = s + c[" .. key() .. "]; c[" .. key() .. "] = s" end
  if r == 12 and depth < 3 then return block() end
  if r == 13 then return pick{"d = d + 1", "o.z = d", "o.z = 1", "k = k - 1", "s = s + #MM", "s = s + #MM"} end  -- (a metamethod: may change all)
  if r == 14 then return "ev(" .. idx[#idx] .. ")" end
  if r == 15 then return pick{"a, b = b, a", "a = u1", "u1 = b", "c = b", "u1, u2 = u2, u1"} end
  -- the rare ones
  return "if " .. pick{"late and ", "late and ", ""} .. idx[#idx] .. " == " .. R(12) .. " then " ..
    (r == 16 and pick{"break", "goto done"} or r == 17 and
     "for q = n, n + " .. pick{"1", "2", "40"} .. " do " .. pick{"a", "u1", "b"} .. "[q] = q + 0.5 end" or store(odd())) .. " end"
end
function block ()
  local i = ({"i", "j", "l"})[depth + 1]
  local lo = pick{"1", "1", "1", "1", "2", "0", depth > 0 and idx[#idx] or "1"}
  local hi = pick{"n", "n", "n", "k", depth > 0 and idx[#idx] or "n", "n + 1", NH and "#a" or "n"}
  depth = depth + 1; idx[depth] = i
  local s = "for " .. i .. " = " .. lo .. ", " .. hi .. pick{"", "", "", "", "", ", 2", ", k"} .. " do "
  if depth == 1 or depth == 2 and R(3) == 1 then s = s .. block() .. "; " end
  for _ = 1, R(NST) do s = s .. "do " .. stmt() .. " end; " end
  idx[depth] = nil; depth = depth - 1
  return s .. "end"
end

print("-- fuzzgen_items.lua seed " .. seed)
print("local NH = " .. tostring(NH))
print([[
local late, u1, u2, o = false
local floor = math.floor
local function get (t, k) return t[k] end
local function put (t, k, v) t[k] = v end
local count, what, at = 0
local function change ()
  count = count + 1
  if not late or count % 5 ~= 0 then return end
  local t = count % 2 == 0 and u1 or u2
  if what == 1 then t[at] = 4 elseif what == 2 then t[at] = "5"
  elseif what == 3 then for i = 13, 40 do t[i] = i + 0.5 end
  elseif what == 4 then o.x = "1" elseif what == 5 then o = {y = 1.5, z = 1, x = 2.5}
  elseif what == 6 and NH then table.insert(t, 1.5)
  elseif what == 6 then t[at] = nil end
end
local function ev (i) if i % 4 == 1 then change() end end
local MM = setmetatable({}, {__len = function () change() return 1 end})
local function mk (n, kind, at)
  local t = {}
  for i = late and 1 or 0, late and n or n + 2 do t[i] = i * 0.5 end
  if kind == 1 then t[at] = 3 elseif kind == 2 then t[at] = "4"
  elseif kind == 3 and not NH then t[at] = nil
  elseif kind == 4 then for i = 1, n do t[i] = i end
  elseif kind == 5 then setmetatable(t, {__index = function (_, k) return -k end}) end
  return t
end]])
local NF = 3
for f = 1, NF do
  print("local function f" .. f .. " (a, b, n, k)\n  local s, c, d = " .. pick{"0", "0.0"} .. ", a, 1\n  " ..
        block() .. "\n  " .. (R(2) == 1 and block() or "") .. "\n  ::done:: return s\nend")
end
print([[
local function show (v)
  return math.type(v) == "float" and string.format("%.14g", v) or tostring(v) end
local function run (name, f, seed)
  local r = seed
  local function rnd (n) r = (r * 1103515245 + 12345) % 2147483648; return r // 65536 % n + 1 end
  for call = 1, 160 do
    late = call > 110
    local n = late and rnd(14) or 12
    local kind = late and rnd(9) or 0
    local a, b = mk(n, kind, rnd(n)), mk(late and rnd(3) == 1 and n - 1 or n, kind == 0 and 0 or rnd(9), 1)
    u1, u2 = rnd(2) == 1 and a or mk(n, 0, 1), b
    o = {x = 1.5, y = 2.5, z = 2}; what, at = rnd(6), rnd(n)
    local ok, v = pcall(f, a, b, n, rnd(3))
    local out = {name, call, tostring(ok), show(v), show(o.x), show(o.y)}
    for i = 0, 14 do out[#out + 1] = show(rawget(a, i)); out[#out + 1] = show(rawget(b, i)) end
    if late or call % 20 == 0 then print(table.concat(out, " ")) end
  end
end]])
for f = 1, NF do print(string.format("run('f%d', function (...) return (f%d(...)) end, %d)", f, f, R(1 << 20))) end
