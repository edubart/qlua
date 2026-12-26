-- fuzzgen_vpairs.lua SEED: loops over 'pairs' and 'next' in the value compiler
-- (vnextturn, ljit_v_loop.c): tables with fields, items, holes, both or nothing; keys and
-- values of one type or several; nested ones, breaks, stores to fields that exist.  The
-- order of string keys depends on the seed of their hash: only with STRKEYS set, for two
-- builds with the same fixed 'luai_makeseed'
local KEY = os.getenv("STRKEYS") and "'k' .. " or "0.25 + "
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w("local function key (i) return " .. KEY .. "i end")
w [[
local function hash (n, f) local t = {} for i = 1, n do t[key(i)] = f(i) end return t end
local function list (n, f) local t = {} for i = 1, n do t[i] = f(i) end return t end
local function holes (n, f) local t = list(n, f) for i = 2, n - 1, 3 do t[i] = nil end return t end
local function gone (n, f) local t = hash(n, f) for i = 1, n, 2 do t[key(i)] = nil end return t end
local function sparse (n, f) local t = {} for i = 1, n do t[i * 1000] = f(i) end return t end
local function int (i) return i end
local function flt (i) return i * 0.5 end
local function bool (i) return i % 3 == 0 end
local function str (i) return "v" .. i % 5 end
local function tab (i) return {x = i, y = 2} end
local function mix (i) return i % 7 == 6 and "a" or i end
local objs = {}
local function any (i) local o = objs[i % 3] or {x = i} objs[i % 3] = o return ({i, i * 0.5, "v" .. i % 3, i % 2 == 0, o})[i % 5 + 1] end
local function keys (n, f) local t = {[true] = f(0)} for i = 1, n do t[({i * 100, 0.5 + i, i % 4 == 2})[i % 3 + 1] ] = f(i) end return t end
local obj = setmetatable({a = 1}, {__pairs = function (t) return next, {c = 3}, nil end})
local meta = setmetatable({a = 1}, {__index = {c = 3}})
local function num (v) return type(v) == "number" and v or type(v) == "string" and #v or type(v) == "table" and v.x or v and 1 or 0 end
]]
local function gen (f)
  local depth, lines, id = 0, 0, 0
  local vars = {}
  local function V () return #vars > 0 and pick(vars) or "n" end
  local function T () return pick{"t", "t", "u", "o"} end
  local block
  local function stat ()
    lines = lines + 1
    local k, v = R(17), V()
    if k <= 3 then w("n = (n * 3 + num(" .. v .. ")) % 100003")
    elseif k == 4 then w("n = n + 1")
    elseif k == 5 then w("if " .. pick{v .. " == " .. V(), "n % 5 == 2", v .. " == key(3)", v .. " == 4", v} .. " then"); block(2); w "end"
    elseif k == 6 and percent(50) then w("if " .. pick{"n % 7 == 3", v .. " == key(5)", v .. " == 7"} .. " then break end")
    elseif k == 7 then w("if type(" .. v .. ") == 'number' then s = s + " .. v .. " end")
    elseif k == 8 then w("p.k1 = n")
    elseif k == 9 then w("last = " .. v)
    elseif k == 10 then w("p.k1 = p.k1 + 1")
    elseif k == 11 then w("q[" .. v .. "] = " .. pick{V(), "n", "nil"})
    elseif k == 12 then w("n = n + num(q[" .. v .. "])")
    elseif k == 13 then w("if " .. v .. " == last then n = n + 7 end")
    elseif depth < 3 and lines < 25 then
      depth = depth + 1; id = id + 1
      local a, b, c = "a" .. id, "b" .. id, R(8)
      if c <= 5 then w(("for %s, %s in pairs(%s) do"):format(a, b, T()))
      elseif c == 6 then w(("for %s in pairs(%s) do"):format(a, T())); b = a
      elseif c == 7 then w(("for %s, %s in next, %s do"):format(a, b, T()))
      else w(("for %s = 1, %d do"):format(a, R(4))); b = a end
      local n = #vars
      vars[n + 1] = a; vars[n + 2] = b
      block(3)
      vars[n + 1] = nil; vars[n + 2] = nil
      w "end"
      depth = depth - 1
    else w("s = s + 0.5") end
  end
  function block (n) for _ = 1, R(n) do stat() end end
  w("function f" .. f .. " (t, u, o, p)")
  w "local n, s, last, q = 1, 0.5, 0, {}"
  w(("for k, v in %s do"):format(pick{"pairs(t)", "pairs(t)", "next, t"}))
  vars[1], vars[2] = "k", "v"; depth = 1
  block(5)
  w "end"
  w "return n, s, num(q[3]), type(last) == 'table' or last end"
end
w "local f1, f2, f3"
for f = 1, 3 do gen(f) end
local kinds, vals = {"hash", "hash", "list", "holes", "gone", "sparse", "keys"}, {"int", "int", "flt", "bool", "str", "tab", "mix", "any"}
for f = 1, 3 do
  local function table_ ()
    if percent(6) then return pick{"obj", "meta", "{}", "{x = 1, 2, 3}"} end
    return ("%s(%d, %s)"):format(pick(kinds), R(0, 12), pick(vals))
  end
  local t, u, o = table_(), table_(), table_()
  w(("do local t, u, o = %s, %s, %s local p = {k1 = 1} for turn = 1, %d do"):format(t, u, percent(30) and "t" or o, R(4, 9)))
  if percent(40) then w(("if turn == %d then t = %s end"):format(R(3, 6), table_())) end
  if percent(20) then w("t[key(1)] = nil") end
  w(("print(turn, pcall(f%d, t, u, o, %s)) end end"):format(f, pick{"p", "p", "{k1 = 1.5}"}))
end
finish()
