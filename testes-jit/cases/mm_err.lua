-- errors inside metamethods that are Lua functions: message, position and
-- names at each level, error objects, the full traceback, the loop goes on
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make = M.hot, M.forms, M.make

for _, form in ipairs(forms) do
  local mode, count = 0, 0
  local mt = {}
  mt[form.ev] = function (a, b)
    count = count + 1
    if count % 4 ~= 0 then
      return form.name == "selfkey" and type or 1
    end
    local undef
    if mode == 1 then error("E1")
    elseif mode == 2 then error("E2", 2)       -- position of the operation
    elseif mode == 3 then error("E3", 3)
    elseif mode == 4 then error({}, 2)
    elseif mode == 5 then error()
    elseif mode == 6 then return undef.x       -- names inside the metamethod
    elseif mode == 7 then return a.nofield.y + 1
    elseif mode == 8 then return undef + a.v
    elseif mode == 9 then return string.rep()
    elseif mode == 10 then return undef()
    end
    return form.name == "selfkey" and type or 1
  end
  local o = setmetatable({v = 1}, mt)
  local f = make(form, o, setmetatable({v = 2}, mt))
  for m = 1, 10 do
    if form.ev ~= "__index" or m ~= 7 then
      mode = m
      hot(form.name .. "." .. m, function () count = 0; return f(9) end, 12)
    end
  end
  mode = 1
  local tb
  for it = 1, 12 do
    count = 0
    local _, t = xpcall(f, debug.traceback, 9)
    if t ~= tb then print(t); tb = t end
  end
end

-- three levels of metamethods, the error in the last
local V = {}
V.__add = function (a, b) local r = a * b; return r end
V.__mul = function (a, b) local r = a.missing; return r end
V.__index = function (t, k)
  if t.on then error("deep " .. k, t.level) end
  return 1
end
local a = setmetatable({on = false, level = 1}, V)
local function deep (a) local s = 0 for i = 1, 10 do s = a + a end return s end
for level = 1, 5 do
  a.level = level
  hot("deep." .. level, function (it) a.on = it > 30; return deep(a) end)
  local _, tb = xpcall(deep, debug.traceback, a)
  print(tb)
end

-- pcall inside a metamethod and around it; the results after an error
local P = {__add = function (a, b)
  local ok, e = pcall(function () return a.x.y end)
  return e
end, __sub = function (a, b) return pcall(error, "in") end}
local p = setmetatable({}, P)
hot("pcall", function ()
  local r, s
  for i = 1, 10 do r = p + 1; s = p - 1 end
  return r, s
end)
local Q = {__add = function (a, b) if b == 7 then error("seven") end return b end}
local q = setmetatable({}, Q)
hot("around", function ()
  local s, bad = 0, 0
  for i = 1, 20 do
    local ok, r = pcall(function () return q + i end)
    if ok then s = s + r else bad = bad + 1 end
  end
  return s, bad
end)

-- the state of the loop when the error leaves it
hot("state", function ()
  local s, t = 0, 0.5
  local ok, e = pcall(function ()
    for i = 1, 20 do s = s + i; t = t * 2; s = s + (q + i) end
  end)
  return s, t, e
end)

-- no metamethod: names of the operands, after the metamethod ran for others
local good = setmetatable({}, {__add = function () return 1 end,
  __index = function () return 1 end, __lt = function () return true end,
  __concat = function () return "c" end, __unm = function () return 1 end,
  __len = function () return 1 end, __call = function () return 1 end,
  __band = function () return 1 end, __newindex = function () end})
local bad = {field = {}}
for _, e in ipairs{"x + 1", "1 + x", "x + x", "x.y.z", "x.y", "x[1]", "-x", "#x",
                   "x .. 'a'", "'a' .. x", "x < 1", "1 < x", "x < x", "x()",
                   "x & 1", "1.5 & x", "x:foo()", "up + 1", "up.y", "up()", "t.field + 1",
                   "t.field.y.z", "t.field()"} do
  local f = assert(load("local up = ...\nlocal t = {}\nreturn function (x, v)\n" ..
    "up = x; t.field = x; local r\nfor i = 1, 6 do if i == 5 then x = v; up = v; t.field = v end\nr = " ..
    e .. "\nend\nreturn r end", "=e"))()
  for _, v in ipairs{bad, "nil", true, "s"} do
    if v == "nil" then v = nil end
    hot(e .. " " .. type(v), function () return f(good, v) end, 12)
  end
end

-- metamethods that cannot be called or indexed
for _, form in ipairs(forms) do
  for _, v in ipairs{42, true, "str", {}} do
    local mt = {}
    local o = setmetatable({}, mt)
    local f = make(form, o, setmetatable({}, mt))
    hot(form.name .. " " .. type(v), function (it)
      mt[form.ev] = it > 5 and v or function () return type end
      return f(6)
    end, 12)
  end
end
-- not found, then '__index' chains without an end
local loop = {}
loop.__index = loop; loop.__newindex = loop
setmetatable(loop, loop)
hot("loop", function () local l = loop; local r for i = 1, 3 do r = l.x end return r end, 9)
hot("loop2", function () local l = loop for i = 1, 3 do l.x = 1 end end, 9)
