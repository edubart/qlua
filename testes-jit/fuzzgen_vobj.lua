-- fuzzgen_vobj.lua SEED: loops that make small objects: carried from turn to
-- turn, swapped, shared by two variables, one in another's field, given to
-- outer tables, made in branches, with fields of changing types and late keys
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local names = setmetatable({}, {__mode = "k"})
local function show (v, d, seen)
  if type(v) == "table" then
    if seen[v] then return "#" .. seen[v] end
    seen.n = seen.n + 1; seen[v] = seen.n
    if d > 4 then return "T" end
    local s = {}
    for i = 1, 3 do s[i] = show(rawget(v, i), d + 1, seen) end
    for _, k in ipairs{"x", "y", "z", "o", "late"} do s[#s + 1] = k .. "=" .. show(rawget(v, k), d + 1, seen) end
    return "{" .. table.concat(s, " ") .. "}"
  end
  return math.type(v) == "float" and ("%.14g"):format(v) .. "f" or tostring(v)
end
local function out (...) local t, seen = table.pack(...), {n = 0}
  for i = 1, t.n do t[i] = show(t[i], 0, seen) end
  print(table.concat(t, " ")) end
local function obj (i) return {x = i * 1.5, y = i, z = i} end
]]
if METAS then w [[
local function class (k)
  local C = {y = 0.25 * k, z = k}
  C.__index = C
  local function new (x, y) return setmetatable({x = x, y = y}, C) end
  C.__add = function (a, b) local r = setmetatable({x = a.x + b.x, y = a.y - b.y}, C) return r end
  C.__sub = function (a, b) return new(a.x - b.x, b.y) end
  C.__mul = function (a, b) return new(a.x * b, a.y) end
  C.__unm = function (a) return new(-a.x, a.z) end
  C.__lt = function (a, b) return a.x < b.x end
  function C:dot (b) return self.x * b.x + self.y * b.y end
  function C:set (v) self.x = v; return self end
  return C
end
local C1, C2, C3 = class(1), class(2), class(3)
C2.__eq = function (a, b) return a.x == b.x end
C3.__index = function (t, k) return k == "y" and 0.5 or C1[k] end
function obj (i) return setmetatable({x = i * 1.5, y = i, z = i}, C1) end
C3.__newindex = function (t, k, v) rawset(t, k, k == "late" and 7 or v) end
]] end
local function gen (f)
  local NO, depth, lines, nl = R(2, 4), 0, 0, 0
  local idx, inner = {"i"}, {}     -- 'inner': locals of blocks with objects
  local sh = R(3)                  -- shape: x y, x y z, items
  local num
  local function O ()
    if #inner > 0 and chance(2) then return inner[R(#inner)] end
    return "a" .. R(NO)
  end
  local function fld ()
    if sh == 3 then return pick{"[1]", "[2]"} end
    return sh == 2 and pick{".x", ".y", ".z"} or pick{".x", ".y"}
  end
  function num ()
    local k = R(12)
    if k <= 4 then return O() .. fld()
    elseif k == 5 then return idx[R(#idx)]
    elseif k == 6 then return "s"
    elseif k == 7 then return pick{"0.5", "2", "1.25", "3", "0", "-1"}
    elseif k == 8 then return "P" .. pick{".x", ".y"}
    elseif k == 9 and sh == 3 then return "#" .. O()
    else return ("(%s %s %s)"):format(O() .. fld(), pick{"+", "-", "*"}, pick{idx[R(#idx)], "0.5", "1", O() .. fld()}) end
  end
  local function sum () return ("%s %s %s"):format(num(), pick{"+", "-", "+"}, num()) end
  local new0
  local function new ()
    if METAS and percent(85) then
      return ("setmetatable(%s, %s)"):format(new0(), percent(80) and "C1" or pick{"C1", "C2", "C3"})
    end
    return new0()
  end
  function new0 ()
    if sh == 3 then return ("{%s, %s}"):format(sum(), num()) end
    local z = sh == 2 and ", z = " .. num() or ""
    if percent(4) then return ("{y = %s, x = %s%s}"):format(num(), sum(), z) end
    if percent(4) then return "{x = " .. num() .. "}" end
    if percent(4) then return "{x = 1, y = 2, o = " .. O() .. "}" end
    return ("{x = %s, y = %s%s}"):format(sum(), num(), z)
  end
  local function cond ()
    return pick{idx[R(#idx)] .. pick{" % 2 == 0", " % 3 == 1", " == 5", " < 4", " > 6"},
      num() .. pick{" < ", " > ", " <= "} .. num(), O() .. " == " .. O(), O() .. " ~= " .. O()}
  end
  local block
  local function stat ()
    lines = lines + 1
    if METAS and percent(35) then
      local a, b = O(), O()
      return w((pick{"%s = %s + %s", "%s = %s - %s", "%s = %s * 0.5", "%s = -%s", "%s = %s",
                     "if %s < %s then s = s + 1 end", "s = s + %s:dot(%s)", "%s:set(%s.x)",
                     "s = s + #%s", "%s = getmetatable(%s) and %s"}):format(a, b, O()))
    end
    local k = R(32)
    if k <= 7 then w(O() .. " = " .. new())
    elseif k <= 13 then w(O() .. fld() .. " = " .. sum())
    elseif k <= 15 then w("s = s * 0.5 + " .. num())
    elseif k == 16 then w("s = (s + " .. num() .. ") % 1000")
    elseif k == 17 then w(O() .. " = " .. O())
    elseif k == 18 then local a, b = O(), O(); w(a .. ", " .. b .. " = " .. b .. ", " .. a)
    elseif k == 19 then w(pick{"P.o = ", "G[i & 7] = "} .. O())
    elseif k == 20 then w(O() .. pick{".o = ", ".late = "} .. pick{O(), num()})
    elseif k == 21 then w(O() .. fld() .. " = " .. (chance(3) and pick{"nil", "true", "'s'", "P"} or num()))
    elseif k == 22 then local v = pick{"o", "late"}; local a = O(); w(("if %s.%s then s = s + 1 end"):format(a, v))
    elseif k == 23 then w("P" .. pick{".x", ".y"} .. " = " .. num())
    elseif k == 24 then w("if " .. cond() .. pick{" then break end", " then return s, a1, a2 end"})
    elseif k <= 28 and depth < 4 then
      depth = depth + 1; w("if " .. cond() .. " then"); block(3)
      if chance(2) then w("else"); block(3) end
      w("end"); depth = depth - 1
    elseif k <= 30 and depth < 3 and lines < 30 then
      nl = nl + 1; local v = "j" .. nl; depth = depth + 1
      if chance(3) then w("local " .. v .. " = 1 while " .. v .. " < 6 do"); idx[#idx + 1] = v; block(4); w(v .. " = " .. v .. " + 1 end")
      else w(("for %s = %s do"):format(v, pick{"1, 3", "1, n % 5", "i, i + 2", "3, 1, -1"})); idx[#idx + 1] = v; block(5); w "end" end
      idx[#idx] = nil; depth = depth - 1
    else w(O() .. " = " .. new()) end
  end
  function block (n)
    local had = #inner
    if chance(3) then nl = nl + 1; w(("local t%d = %s"):format(nl, new())); inner[had + 1] = "t" .. nl end
    for _ = 1, R(n) do stat() end
    if chance(8) then w "do end" end
    inner[had + 1] = nil
  end
  w("function f" .. f .. " (P, G, n)")
  w "local s = 0"
  for i = 1, NO do
    w((METAS and "local a%d = setmetatable(%s, C1)" or "local a%d = %s"):format(i, percent(15) and i > 1 and "a" .. i - 1 or percent(10) and "P" or
      sh == 3 and pick{"{0, 0}", "{1.5, 2}"} or sh == 2 and pick{"{x = 0, y = 0, z = 1}", "{x = 0.5, y = 1, z = 2}"} or
      pick{"{x = 0, y = 0}", "{x = 0.5, y = 1.5}", "{x = 1, y = 2.5}"}))
  end
  w("for i = " .. pick{"1, n", "1, n", "n, 1, -1", "2, n, 2"} .. " do")
  depth = 1; block(8)
  w "end"
  local r = {"s"}
  for i = 1, NO do r[#r + 1] = percent(80) and "a" .. i or "a" .. i .. fld() end
  w("return " .. table.concat(r, ", ") .. " end")
end
w "local f1, f2, f3"
for f = 1, 3 do gen(f) end
for f = 1, 3 do
  w(("do local P, G = obj(3), {} P[1] = 2; P[2] = 0.5; for turn = 1, %d do"):format(R(6, 12)))
  w(("if turn == %d then P = %s end"):format(R(3, 7), pick{"obj(4)", "{y = 1, x = 2.5}", "{x = 1, y = 2, z = 0.5, 1, 2}", "{x = 's'}"}))
  w(("out(pcall(f%d, P, G, turn * 7)); out(P, G[1], G[3]) end end"):format(f))
end
finish()
