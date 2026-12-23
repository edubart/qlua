-- testes-jit/fuzzgen_alias.lua SEED [NSTMTS] > prog.lua
-- Items of arrays read and written again, with something between the two:
-- one table under several names (locals, an upvalue, a field, an item, an
-- argument of an inlined function), keys that change, are copied, are sums
-- ('j + c') or floats, and events: a hole, a shorter array, a rehash, another
-- metatable, a call, a yield, a hook, a collection.  Every __index and
-- __newindex is logged; the contents are printed by 'rawget'.
local seed, nst = tonumber(arg[1]) or 1, tonumber(arg[2]) or 40
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local O = {}
local function out (s) O[#O + 1] = s end
local ALLN = {"a", "a", "a", "b", "b", "c", "c", "U", "V", "o.t", "w[1]"}
local NAMES, LOCALT, KEYS
local depth = 0

local function const ()
  return pick{"1", "1", "1", "2", "3", "0", "127", "128", "126", "5"}
end
local pure  -- 'k' and 'm' are only used as keys
local function key ()
  if pure and R(3) > 1 then return pick{"k", "k", "m"} end
  local r = R(12)
  if r <= 5 then return pick(KEYS) end
  if r <= 10 then return pick(KEYS) .. pick{" + ", " + ", " - "} .. const() end
  if r > 10 and R(3) > 1 then return KEYS[1] end
  if r == 11 then return pick{"1", "2", "9", "n", "K", "i // 1", "i * 1.0", "f + 0.5"} end
  return pick{"i + j", "j - i", "n - i", "i & 7", "MX + i", "MN + i"}
end
local ty  -- "int", "flt": the function has numbers of one type in its arrays; or "mix"
local function num ()
  if ty == "int" then return pick{"s", "x", "y", "i", "7", "x + 1", "i + 1", "s"} end
  if ty == "flt" then return pick{"s", "x", "y", "0.5", "s * 0.5", "x + 0.5", "s", "-0.0"} end
  return pick{"s", "x", "y", "i", "j", "0.5", "7", "s * 0.5", "x + 1", "i + 1"}
end
local function val ()
  if R(14) == 1 then return pick{"nil", "nil", "z", "'4'", "true"} end
  return num()
end
local stmt
local function block (n)
  local t = {}
  for _ = 1, n do t[#t + 1] = stmt() end
  return table.concat(t, "\n")
end
-- what happens rarely
local function event ()
  local t, k = pick(NAMES), key()
  return pick{
    t .. "[" .. k .. "] = nil", t .. "[" .. k .. "] = nil", t .. "[" .. k .. "] = z",
    "cut(" .. t .. ", " .. pick{"1", "3", "i", "6"} .. ")", "cut(" .. t .. ", 2)",
    t .. ".x" .. R(9) .. " = i", t .. "[i / 1 + 0.5] = 1",
    "for q = 20, i, -1 do " .. t .. "[q] = nil end " .. t .. ".y1 = 1; " .. t .. ".y2 = 1; " .. t .. ".y3 = 1",
    "meta(" .. t .. ")", "setmetatable(" .. t .. ", nil)", "wipe(" .. t .. ")", "gc()",
    "a, b = b, a", "c = " .. pick{"a", "b", "U"}, "U = " .. pick{"a", "b", "c"}, "o.t = b", "w[1] = a", "V = c",
    "fill(" .. t .. ", " .. pick{"30", "70", "200"} .. ")", "co(" .. t .. ")", "hooked(" .. t .. ")",
    "rawset(" .. t .. ", i, nil)", "tmove(" .. t .. ", i + 1, 12, i)", "i = i + 1", "j = i", "j = j + 1", "f = j / 1", "setl(" .. R(3) .. ")",
    "a = nw()", "z = " .. pick{"nil", "1", "false"},
  }
end
function stmt ()
  local r = R(42)
  local t, k = pick(NAMES), key()
  local A = t .. "[" .. k .. "]"
  if r <= 6 and ty ~= "mix" then return A .. " = " .. A .. pick{" + s", " + x", " - y", ty == "int" and " + 1" or " * 0.5"} end
  if r <= 9 and ty ~= "mix" then return pick{"s = s + ", "x = ", "y = "} .. A end
  if r <= 6 then return A .. " = " .. A .. pick{" + 1", " * 0.5", " + s", " + x", " - i"} end
  if r <= 9 then return pick{"s = s + ", "x = ", "y = ", "s = s * 0.5 + "} .. A end
  if r <= 13 then return A .. " = " .. val() end
  if r <= 15 then
    local B = pick(NAMES) .. "[" .. key() .. "]"
    return A .. ", " .. B .. " = " .. B .. ", " .. A
  end
  if r == 16 then return "do local p = " .. A .. "; if p then " .. A .. " = p + 1 else " .. A .. " = 2 end end" end
  if r == 17 then return pick{"j = i", "j = i + 1", "h = j", "h = i - 1", "j = j - 1", "h = h + 1", "i = i + 1", "f = i / 1", "f = f + 1"} end
  if r == 18 then return "c = " .. pick(LOCALT) end
  if r == 19 then return "bump(" .. t .. ", " .. k .. ")" end
  if r == 20 then return "h = walk(" .. t .. ", " .. pick(KEYS) .. ") % 13" end
  if r == 21 then return "s = s + (at(" .. t .. ", " .. k .. ") or 0)" end
  if r == 22 then return "put(" .. t .. ", " .. k .. ", " .. val() .. ")" end
  if r == 23 then return "swap(" .. t .. ", " .. pick(KEYS) .. ", " .. pick(KEYS) .. ")" end
  if r == 24 then return "do local t = " .. pick(LOCALT) .. "; t[" .. k .. "] = " .. num() .. "; s = s + t[" .. k .. "] end" end
  if r <= 28 then return "if i == " .. pick{"E", "E", "E", "E + 1", "4"} .. " then " .. event() .. " end" end
  if r == 29 and depth < 2 then
    depth = depth + 1
    local s = "if " .. pick{"i > E", "i % 3 == 1", "x and y and x == y", "j < i"} .. " then\n" .. block(R(3)) ..
              (R(2) == 1 and "\nelse\n" .. block(R(2)) or "") .. "\nend"
    depth = depth - 1
    return s
  end
  if r <= 31 and depth < 2 then
    depth = depth + 1
    local s = pick{"for j = 1, 3 do\n", "for j = i, i + 2 do\n", "for h = i + 1, i - 1, -1 do\n"} .. block(1 + R(3)) .. "\nend"
    depth = depth - 1
    return s
  end
  if r > 26 and r ~= 32 and (r > 34 or R(3) > 1) then  -- the item is used, something happens, a number is stored
    local u, q = pick(LOCALT), pick{k, k, k, pick(KEYS), key()}
    local e = pick{u .. "[" .. q .. "] = nil", u .. "[" .. q .. "] = nil", u .. "[" .. q .. "] = z", u .. "[" .. q .. "] = z",
      "put(" .. u .. ", " .. q .. ", nil)", "cut(" .. u .. ", 2)", "wipe(" .. u .. ")", "hooked(" .. u .. ")", "co(" .. u .. ")",
      "j = j + 1", "i = i + 1", "h = j", "j = h", "c = " .. pick(LOCALT), "a, b = b, a", stmt(), stmt(), event()}
    if R(3) > 1 then e = "if " .. pick{"i == E", "i == E", "i % 4 == 2", "j == E"} .. " then " .. e .. " end" end
    if R(3) == 1 then e = e .. "; s = s + (x or 1)" end
    local t = pick(LOCALT)
    return pick{"s = s + ", "x = ", "y = "} .. t .. "[" .. k .. "]; " .. e .. "; " ..
           pick{t, t, u} .. "[" .. pick{k, k, q} .. "] = " .. (ty == "mix" and pick{"s", "i", "0.5", "j", "s * 0.5", "3"} or num())
  end
  if r == 32 then return "log(i, j, h)" end
  if r == 33 then return "do local k = " .. pick(KEYS) .. " + " .. const() .. "; local p = " .. t .. "[k]; " .. pick{"i = i + 1", "k = k + 1", t .. "[i] = 1", "c[k] = z", "log(k)"} .. "; " .. t .. "[k] = p end" end
  return event()
end

out[[
local MX, MN = math.maxinteger, math.mininteger
local L, nl = {}, 0
local function str (v)
  local m = math.type(v)
  if m == "float" then return v ~= v and "nan" or string.format("%.10gf", v) end
  if m then return tostring(v) end
  return type(v) == "table" and "T" or tostring(v)
end
local function log (...)
  nl = nl + 1
  if nl > 4000 then return end
  local t = {...}
  for i = 1, select("#", ...) do t[i] = str(t[i]) end
  L[#L + 1] = table.concat(t, ",")
end
local MT = {__index = function (_, k) log("get", k); return 0.25 end,
            __newindex = function (t, k, v) log("set", k, v); if nl % 3 == 0 then rawset(t, k, v) end end}
local FL = false
local function new (n)
  local t = {}
  for i = 1, n do if FL then t[i] = i * 0.5 else t[i] = i end end
  return t
end
-- (arithmetic on nil and booleans goes on, so that a hole does not end it all)
local function zero (a, b) log("mm", a, b); return tonumber(a) or tonumber(b) or 0 end
local AR = {__add = zero, __sub = zero, __mul = zero, __mod = zero, __idiv = zero, __div = zero,
            __lt = function () return true end, __le = function () return true end}
debug.setmetatable(nil, AR); debug.setmetatable(true, AR)
local U, V, w, o = new(12), new(12), {}, {}
local function cut (t, k)
  for q = 210, k, -1 do t[q] = nil end
  for q = 1, 9 do t["c" .. q] = q end
end
local function meta (t) setmetatable(t, MT) end
local function wipe (t) for k in pairs(t) do t[k] = nil end; for q = 1, 5 do t["w" .. q] = q end end
local function gc () collectgarbage() end
local function fill (t, n) for q = 1, n do rawset(t, q, q) end end
local function co (t) coroutine.wrap(function () t[3] = nil; coroutine.yield(); t[5] = nil end)() end
local function hooked (t)
  local n = 0
  debug.sethook(function ()
    n = n + 1
    for q = 1, debug.getlocal(2, 1) == "a" and 40 or 0 do  -- (not of 'wipe': the order of 'pairs')
      local nm, v = debug.getlocal(2, q)
      if not nm then break end
      if nm:sub(1, 1) ~= "(" then log(nm, v) end
    end
    if n == 6 then for q = 12, 2, -1 do rawset(t, q, nil) end; t.hk1 = 1; t.hk2 = 2; t.hk3 = 3 end
    if n > 12 then debug.sethook() end
  end, "", 1)
end
local function tmove (t, x, y, z) for q = x, y do rawset(t, z + q - x, rawget(t, q)) end end
local function setl (d)
  for q = 1, 40 do
    local nm, v = debug.getlocal(2, q)
    if not nm then break end
    if (d == 1 and nm == "j") or (d == 2 and nm == "i") then debug.setlocal(2, q, v + 1) end
    if d == 3 and nm == "h" then debug.setlocal(2, q, v / 1) end
  end
end
local function nw () return new(12) end
local function at (t, k) return t[k + 1] end
local function put (t, k, v) t[k] = v end
local function bump (t, k) k = k + 1; t[k] = t[k] + 1; k = k + 1; t[k] = 3 end
local function walk (t, k) local p = t[k]; k = k + 1; t[k] = p; return p end
local function swap (t, i, j) local x = t[i]; t[i] = t[j]; t[j] = x end
local function dump (t)
  local r = {}
  for i = -2, 16 do r[#r + 1] = str(rawget(t, i)) end
  for _, i in ipairs{127, 128, 129, 130, 131, MX, MN} do local v = rawget(t, i); if v ~= nil then r[#r + 1] = i .. "=" .. str(v) end end
  return table.concat(r, " ")
end
]]
local nf, types = 3, {}
for f = 1, nf do
 local O0 = O
 -- few names in most functions, so that they find registers
 local few = R(4) > 1
 local sums = R(3) > 1  -- keys that are pending sums all through the loop
 if sums then KEYS = pick{{"k", "m"}, {"k", "i"}, {"k", "m", "i", "j"}} end
 pure = sums and R(4) > 1
 if pure then KEYS = pick{{"i"}, {"i", "j"}} end
 ty = pick{"int", "flt", "mix"}; types[f] = ty == "flt"
 NAMES = few and pick{{"a", "c"}, {"a", "a", "c", "U"}, {"a", "b", "c"}, {"a", "a", "c", "o.t"}} or ALLN
 LOCALT = few and {"a", "a", "c"} or {"a", "a", "b", "c"}
 KEYS = few and pick{{"i"}, {"i", "j"}, {"i", "i", "j"}, {"i", "f"}} or {"i", "i", "j", "j", "h", "f"}
 repeat  -- (again, if it assigns to the variable of a loop)
  O = {}
  out("local function f" .. f .. " (a, b, n, E, K)")
  out("  local c, s, x, y, z, i, j, h, f = a, " .. (ty == "flt" and "0.0, 1.0, 2.0" or "0, 1, 2") .. ", nil, 1, 2, 3, 4.0")
  local kind = R(3)
  if kind == 1 then out("  while i <= n do")
  elseif kind == 2 then out("  for i = 1, n do")
  else out("  repeat") end
  if sums then out("  local k, m = " .. pick{"i + ", "i + ", "j + "} .. const() .. ", " .. pick{"i - ", "i + ", "j - "} .. const()) end
  local b = block(3 + R(nst // 5))
  if sums then  -- (what changes them or their sources)
    b = b:gsub("\n", function () return R(5) == 1 and "\n" .. pick{"k = i + " .. const(), "m = k", "k = m", "k = m; m = i + 2", "j = i",
      "if i == E then k = i - 1 end", "if x == y then m = i + 1 end", "i, j = j, i", "m = i + 3; i = i + 1", "if i % 3 == 0 then k = j - 1 else k = i + 1 end", "log(k, m)", "j = k", "i = i + 1", pure and "j = i + 1" or "k = k + 1", pure and "i = i + 1" or "s = s + k"} .. "\n" or "\n" end)
  end
  out(b)
  if kind ~= 2 then out("  i = i + 1") end
  out("  s = s % 1000003; x = x % 1009; y = y % 1009;" .. (R(3) == 1 and " if j > 12 then j = 1 end; h = h % 13" or "") .. " if f > 12 then f = 1.0 end")
  out(kind == 3 and "  until i > n" or "  end")
  out("  return s, x, y, i, j, h, f, c == a, c == b\nend")
 until load(table.concat(O, "\n"))
 O0[#O0 + 1] = table.concat(O, "\n"); O = O0
end
out("local FT = {" .. tostring(types[1]) .. ", " .. tostring(types[2]) .. ", " .. tostring(types[3]) .. "}")
out(([[
for r = 1, 44 do
  for k, f in ipairs{%s} do
    FL = FT[k]; if (r + k) %% %d == 0 then FL = not FL end
    U, V = new(12), new(12); w[1] = new(12); o.t = new(r %% 2 == 0 and 12 or 140); L = {}; nl = 0
    local a, b = new(%s), new(12)
    if r %% 11 == 0 then U = a; o.t = b end
    if r %% 13 == 0 then w[1] = a; V = b end
    if r %% 3 == 0 then meta(a); meta(b) end; if r %% 7 == 0 then meta(U); meta(o.t) end
    if r > 30 and r %% 5 == 0 then b = a end
    local t = table.pack(pcall(f, a, b, 9, r > 20 and r %% 10 or 0, 3))
    debug.sethook()
    for i = 1, t.n do t[i] = str(t[i]) end
    print(r, k, table.concat(t, " "))
    if r > 14 then print(dump(a)); print(dump(b)); print(dump(U)); print(dump(V)); print(dump(o.t)); print(dump(w[1])); print(table.concat(L, ";")) end
  end
end
]]):format(nf == 3 and "f1, f2, f3", pick{5, 100, 100}, pick{"12", "12", "140"}))
io.write(table.concat(O, "\n"), "\n")
