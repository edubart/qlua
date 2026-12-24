-- metamethods that are no plain Lua function: tail calls, C functions,
-- vararg functions, callable tables; '__call' in all kinds of calls; to-be-
-- closed variables in metamethods
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make, str = M.hot, M.forms, M.make, M.str

for _, form in ipairs(forms) do
  local ismethod = form.name == "selfkey"
  local o, p, seen
  local function plain (...) seen = select("#", ...); return ismethod and type or seen, 2, 3 end
  local obj = setmetatable({}, {__call = function (self, ...) seen = select("#", ...); return ismethod and type or seen end})
  local kinds = {
    {"tail", function (a, b) return plain(a, b, 1) end},
    {"tailC", function (a, b) if ismethod then return rawget(_G, "type") end return select("#", a, b) end},
    {"tailobj", function (a, b) return obj(a, b) end},
    {"tailvararg", function (...) return plain(...) end},
    {"C", ismethod and function () return type end or type},
    {"Cselect", ismethod and plain or rawequal},
    {"obj", obj},
    {"obj2", setmetatable({}, {__call = obj})},
    {"wrap", nil},
    {"close", function (a, b)
      local c <close> = setmetatable({}, {__close = function () seen = "closed" end})
      return ismethod and type or 5, 6 end},
    {"closeerr", function (a, b)
      local c <close> = setmetatable({}, {__close = function (_, e) error("in close", 0) end})
      return ismethod and type or 5, 6 end},
  }
  for _, k in ipairs(kinds) do
    local mt = {}
    o, p = setmetatable({}, mt), setmetatable({}, mt)
    local f = make(form, o, p)
    hot(form.name .. "." .. k[1], function ()
      seen = nil
      mt[form.ev] = k[2] or coroutine.wrap(function (...)
        while true do coroutine.yield(ismethod and type or select("#", ...)) end end)
      return f(6), seen
    end, 20)
  end
end

-- '__call': arguments and results of each form of call
local log
local K = setmetatable({}, {__call = function (self, ...)
  local i = debug.getinfo(1, "nt")
  log = tostring(i.name) .. "/" .. i.namewhat .. "/" .. tostring(i.istailcall) .. "/" .. i.extraargs
  return select("#", ...), ...
end})
local t = {k = K}
function t.new () return K end
local function va (...) return K(...) end
local function va2 (...) local a, b, c = K(...); return a, b, c end
local function calls (k)
  local s = ""
  local function add (...) s = s .. str(...) .. " " .. log .. ";\n" end
  for i = 1, 4 do
    s = ""
    add(k()); add(k(i)); add(k(i, 0.5, nil)); add((k(i, 2)))
    local a, b, c, d = k(7, 8); add(a, b, c, d)
    k(1); add()
    add(t.k(i)); add(t:k(i)); add(K(1)); add(t.new()(3)); add(k(k(i)))
    add(va(1, 2, 3)); add(va()); add(va2(1, 2, 3, 4)); add(#{k(1, 2, 3)})
    add(pcall(k, 1)); add(select(2, k(9)))
  end
  return s
end
hot("calls", function () return calls(K) end)
hot("tail", function () local function f (n) return K(n) end
  local s = "" for i = 1, 5 do s = str(f(i)) end return s, log end)
-- as an iterator
hot("iterator", function ()
  local s = 0
  local it = setmetatable({}, {__call = function (self, st, i)
    log = str(debug.getinfo(1, "n").name)
    if i < st then return i + 1, i * 2 end end})
  for i, j in it, 10, 0 do s = s + i * j end
  return s, log
end)
-- chains of '__call'
local ch = function (...) return select("#", ...), debug.getinfo(1, "t").extraargs end
for i = 1, 15 do ch = setmetatable({}, {__call = ch}) end
hot("chain 15", function () local a, b for i = 1, 5 do a, b = ch(1, 2) end return a, b end)
local ch16 = setmetatable({}, {__call = ch})
hot("chain 16", function () return ch16(1, 2) end)
-- replaced or missing in the loop
hot("replaced", function (it)
  local mt = {}
  local o, s = setmetatable({}, mt), ""
  mt.__call = function (self, i)
    if i == 4 then mt.__call = function (self, i) return -i end end
    if i == 0 then mt.__call = nil end
    return i
  end
  for i = 1, 8 do s = s .. o(i) .. " " end
  mt.__call = nil
  return s, pcall(function () for i = 1, 3 do o(i) end end)
end)

-- to-be-closed variables whose '__close' is a Lua function, in the caller of
-- operators and in the metamethods: order, results kept, errors, yields
local order
local function closer (n, bad) return setmetatable({}, {__close = function (_, e)
  order = order .. n .. ":" .. tostring(e) .. " "
  if bad then error(n .. "!", 0) end end}) end
local X = {}
X.__add = function (a, b)
  local c1 <close> = closer("a" .. b, b == 4)
  local c2 <close> = closer("b" .. b)
  if b == 5 then error("mm", 0) end
  return b, "extra"
end
local x = setmetatable({}, X)
hot("closing", function ()
  order = ""
  local s = ""
  for i = 1, 6 do
    local c <close> = closer("L" .. i)
    s = s .. str(pcall(function () local r = x + i; return r end)) .. ","
  end
  return s, order
end)
hot("closing yields", function ()
  local Y = setmetatable({}, {__add = function (a, b)
    local c <close> = setmetatable({}, {__close = function () coroutine.yield("c" .. b) end})
    return b * 10, 1 end})
  local co = coroutine.wrap(function () local s = 0 for i = 1, 4 do s = s + (Y + i) end return s end)
  return co(), co(), co(), co(), co()
end)
