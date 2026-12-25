-- the frame of the caller as a metamethod sees and changes it: locals,
-- '(temporary)' slots, upvalues; variables that both share
collectgarbage("stop")  -- (a collection clears dead slots)
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make = M.hot, M.forms, M.make
local getlocal, setlocal = debug.getlocal, debug.setlocal

local tags = {}
local function name (v)
  local t = type(v)
  if tags[v] then return tags[v] end
  -- (dead slots may have addresses)
  return (t == "number" or t == "string" or t == "boolean" or t == "nil") and tostring(v) or t
end
local function dump (level, named)  -- 'named': without '(temporary)' slots
  local s, i = {}, 1
  while true do
    local n, v = getlocal(level + 1, i)
    if not n then break end
    if not named or n ~= "(temporary)" then s[#s + 1] = (n == "(temporary)" and "" or n .. "=") .. name(v) end
    i = i + 1
  end
  return table.concat(s, " ")
end

-- all slots of the operation's frame, live and dead, and their number
for _, form in ipairs(forms) do
  local mt, s = {}, nil
  local function mm (a, b, c)
    s = dump(1) .. " | " .. dump(2)
    return form.name == "selfkey" and type or 1
  end
  mt[form.ev] = mm
  local o, p = setmetatable({}, mt), setmetatable({}, mt)
  tags = {[o] = "O", [p] = "P", [mm] = "MM", [type] = "TYPE"}
  local f = make(form, o, p)
  hot("dump " .. form.name, function () f(5); return s end, 12)
end
tags = {}

-- numbers of a loop, integers and floats, some changed in this iteration (a dead
-- slot may have an older value)
local s
local D = setmetatable({}, {__index = function (t, k) s = s .. dump(2, true) .. "\n"; return 0.25 end,
                            __add = function (a, b) s = s .. dump(2, true) .. "\n"; return b end})
local function numbers (d, n)
  local x, y, z = 0, 0.5, 1
  for i = 1, n do
    x = x + i
    y = y * 0.5 + x
    local t = y - z
    z = z + d.w
    if i % 2 == 0 then x = x + (d + t) end
  end
  return x, y, z
end
hot("numbers", function (it) s = ""; local x, y, z = numbers(D, 4); return s, x, y, z end)

-- debug.setlocal on the caller: its variables, the loop's state, operands
local what, value, at
local function change (n)
  if n == at then
    for i = 1, 100 do
      local name = getlocal(3, i)
      if not name then break end
      if name == what then setlocal(3, i, value) end
    end
  end
end
local C = setmetatable({}, {__index = function (t, k) change(k); return 1 end,
  __add = function (a, b) change(b); return 1 end,
  __lt = function (a, b) change(type(b) == "number" and b or a); return true end})
local function victim (c, n)
  local x, y, u = 0, 0.5, "u"
  for i = 1, n do
    x = x + i
    local v = c[i]
    y = y + x * v
    v = v + (c + i)
    if c < i then x = x + v end
    x = x + v
  end
  return x, y, u
end
hot("setlocal none", function () at = 0; return victim(C, 10) end)
for _, e in ipairs{{"x", 1000}, {"x", 0.5}, {"y", 7}, {"y", "8"}, {"i", 50},
                   {"v", 100}, {"v", 0.25}, {"v", {}}, {"x", "nil"}, {"c", {}}, {"n", 1},
                   {"u", 3}} do
  hot("setlocal " .. e[1] .. " " .. M.str(e[2]), function (it)
    what, value, at = e[1], e[2], it > 20 and 5 or 0
    if value == "nil" then value = nil end
    return victim(C, 10)
  end)
end

-- temporaries of an expression that is being evaluated: arguments already
-- there, the function to be called, operands of an outer operation
local function sum3 (a, b, c) return a + b * 10 + c end
local function other3 () return 0.5 end
local T = setmetatable({}, {__add = function (a, b)
    if b == at then
      for i = 1, 100 do
        local name, v = getlocal(2, i)
        if not name then break end
        if name == "(temporary)" and rawequal(v, what) then setlocal(2, i, value) end
      end
    end
    return b
  end})
local function pending (t, n, f)
  local s = 0
  for i = 1, n do
    s = s + f(-7, t + i, 3)
    s = s + #((i .. "abcd") .. (t + i))
    local k = {-7, t + i, 3}
    s = s + k[1] + k[2]
  end
  return s
end
for _, e in ipairs{{-7, 1000}, {-7, 0.25}, {-7, {}}, {sum3, other3}, {"4abcd", "x"}, {-8, 1}} do
  hot("temporaries " .. name(e[1]) .. " " .. name(e[2]), function (it)
    what, value, at = e[1], e[2], it > 20 and 4 or 0
    return pending(T, 8, sum3)
  end)
end

-- a local of the caller that is an upvalue of the metamethod
local function shared (mode)
  local x, y = 0, 1.5
  local o = setmetatable({}, {
    __index = function (t, k) x = x + 100; return k end,
    __add = function (a, b) if mode == 2 and b == 6 then x = x + 0.5 end; y = y + b; return x end,
    __lt = function (a, b) if mode == 3 and x > 500 then x = "10" end return true end})
  local z = 0
  for i = 1, 8 do
    x = x + i
    z = z + o[i]
    z = z + (o + i)
    if o < o then z = z + x end
  end
  return x, y, z
end
for mode = 1, 3 do hot("shared " .. mode, function () return shared(mode) end) end
hot("shared loop variable", function ()
  local get, s = nil, 0
  local o = setmetatable({}, {__unm = function () return get() end})
  for i = 1, 10 do
    local j = i * 2
    get = function () j = j + 1; return j + i end
    s = s + -o + j
  end
  return s
end)

-- debug.setupvalue and upvaluejoin on the caller and on the metamethod itself
local U = {}
local uo = setmetatable({}, U)
local k1, k2 = 10, 0.5
local function uses () local s = 0 for i = 1, 10 do s = s + (uo + i) * k1 end return s end
U.__add = function (a, b)
  if b == 5 then
    for i = 1, 10 do
      local n = debug.getupvalue(uses, i)
      if n == "k1" then debug.setupvalue(uses, i, k1 == 10 and 20.5 or 10) end
    end
  end
  return b + k2
end
hot("setupvalue caller", function (it) k1 = 10; return uses(), k1 end)
local factor = 2
local function self (a, b)
  if b == 5 then
    for i = 1, 10 do
      if debug.getupvalue(self, i) == "factor" then debug.setupvalue(self, i, "3") end
    end
  end
  return b * factor
end
U.__add = self
hot("setupvalue self", function (it) factor = 2; k1 = 1; return uses(), factor end)

-- the metamethod's own frame: parameters, extra arguments, changes of them
local E = setmetatable({}, {__add = function (a, b, c, ...)
    setlocal(1, 2, 50)
    local n, v = getlocal(1, -1)
    return b + (c == nil and 1 or 0) + (n and 1000 or 0)
  end, __mul = function (...)
    local n, v = getlocal(1, -2)
    setlocal(1, -2, 9)
    return n == "(vararg)" and v + select(2, ...) or 0
  end})
hot("own frame", function () local s = 0 for i = 1, 8 do s = s + (E + i) + (E * i) end return s end)
