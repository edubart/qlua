-- metamethods that are Lua functions: every operation (and form of operand),
-- what the function gets, how its results are used (none, nil, false, more
-- than one; comparisons turn them into booleans)
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make, str = M.hot, M.forms, M.make, M.str

local o, p, seen
local function name (v)
  if rawequal(v, o) then return "O" elseif rawequal(v, p) then return "P" end
  return type(v) == "number" and math.type(v) .. ":" .. v or tostring(v)
end
local function m (self, x) return "method" end

for _, form in ipairs(forms) do
  local mt, mode = {}, 1
  -- fixed parameters, more than there are arguments
  mt[form.ev] = function (a, b, c, d)
    seen = name(a) .. "," .. name(b) .. "," .. name(c) .. "," .. name(d)
    if form.name == "selfkey" then return m end
    if mode == 1 then return a
    elseif mode == 2 then return
    elseif mode == 3 then return nil
    elseif mode == 4 then return false
    elseif mode == 5 then return 0, false, 3
    elseif mode == 6 then return nil, true
    else return 7 end
  end
  o, p = setmetatable({}, mt), setmetatable({}, mt)
  local f = make(form, o, p)
  for m = 1, 7 do
    mode = m
    hot(form.name .. "." .. m, function ()
      seen = "-"
      local r = f(5)
      return name(r), seen
    end, 20)
  end
  -- vararg: the number of arguments
  mt[form.ev] = function (...)
    seen = select("#", ...) .. ":" .. name((select(select("#", ...), ...)))
    if form.name == "selfkey" then return m end
    return ...
  end
  hot(form.name .. ".vararg", function () return name(f(5)), seen end, 20)
  -- fewer parameters than arguments
  mt[form.ev] = function () seen = "none"; return form.name == "selfkey" and m or 1 end
  hot(form.name .. ".noparam", function () return name(f(5)), seen end, 20)
end

-- comparisons in conditions: both senses, results that are not booleans
local ret
local mt = {__lt = function () return ret end, __le = function () return ret end,
            __eq = function () return ret end}
local a, b = setmetatable({}, mt), setmetatable({}, mt)
local function conds (a, b)
  local s = 0
  for i = 1, 10 do
    if a < b then s = s + 1 end
    if not (a < b) then s = s + 10 end
    if a <= b then s = s + 100 else s = s + 1000 end
    if a == b then s = s + 10000 end
    if a ~= b then s = s + 100000 end
    if a > 1 then s = s + 1000000 end
    if not (2 >= a) then s = s + 10000000 end
    while a < b and s < 0 do s = s + 1 end
  end
  local v = a < b and "t" or "f"
  return s, v, (a <= b) or "no", not (a == b)
end
for _, r in ipairs{true, false, 0, "nil", "x"} do
  ret = r
  if r == "nil" then ret = nil end
  hot("cond." .. tostring(r), function () return conds(a, b) end)
end
hot("cond.mix", function (it) ret = it % 3 == 0; return conds(a, b) end, 9)

-- '__eq' is not called for: the same object, other types, rawequal, constants;
-- the first operand's is tried first, then the second's
local n = 0
local e1 = {__eq = function (x, y) n = n + 1; return x.v == y.v end}
local e2 = {__eq = function (x, y) n = n + 100; return true end}
local x, y = setmetatable({v = 1}, e1), setmetatable({v = 1}, e1)
local z, w = setmetatable({v = 1}, e2), {v = 2}
local function eqs (x, y, z, w)
  local s = ""
  for i = 1, 5 do
    s = str(x == x, x == y, x == z, z == x, x == w, w == x, w == z, w == w,
            x == 1, x == "a", x == nil, rawequal(x, y), x ~= y, x ~= x)
  end
  return s
end
hot("eq", function () n = 0; local s = eqs(x, y, z, w); return s, n end)
