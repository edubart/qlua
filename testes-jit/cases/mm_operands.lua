-- which operand's metamethod runs, and through what: strings have arithmetic
-- metamethods of their own (C functions, which then call the other operand's:
-- one more level, no yields), userdata, metamethods called by C functions
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, str = M.hot, M.str

local function kind (v) return type(v) == "number" and math.type(v) .. v or
  type(v) == "string" and "'" .. v .. "'" or type(v) == "table" and v.name or type(v) end
local tb, yieldable
local function class (name)
  local mt = {}
  for _, e in ipairs{"add", "sub", "mul", "div", "mod", "pow", "idiv", "band", "shl",
                     "concat", "lt", "le", "eq"} do
    mt["__" .. e] = function (a, b)
      yieldable = coroutine.isyieldable()
      tb = debug.traceback(name)
      return name .. e .. "(" .. kind(a) .. "," .. kind(b) .. ")"
    end
  end
  return setmetatable({name = name}, mt)
end
local A, B, plain = class("A"), class("B"), {name = "plain"}
local none = setmetatable({name = "none"}, {})
local vals = {A, B, plain, none, "10", "x", "", 3, 1.5, true, io.stdout}
local exprs = {"a + b", "a - b", "a * b", "a // b", "a ^ b", "a & b", "a << b", "a .. b",
  "a < b", "a <= b", "a > b", "a == b", "a ~= b", "a .. 1 .. b", "1.5 .. a .. b", "a .. '' .. b"}
for _, e in ipairs(exprs) do
  local f = assert(load("local a, b = ...\nlocal r\nfor i = 1, 3 do r = " .. e .. " end\nreturn r", "=e"))
  hot(e, function ()
    local s = ""
    for i, a in ipairs(vals) do
      for j, b in ipairs(vals) do
        yieldable = nil
        s = s .. str(pcall(f, a, b)) .. " " .. tostring(yieldable) .. ((i + j) % 4 == 0 and "\n" or ";")
      end
    end
    return s
  end, 12)
  for _, p in ipairs{{A, "10"}, {"10", A}, {"x", B}, {none, B}, {2, B}} do
    tb = nil
    pcall(f, p[1], p[2])
    print(e, kind(p[1]), kind(p[2]), tb)
  end
end

-- the loop's operand changes from an object to a string and back
hot("string first", function (it)
  local s, a = "", A
  for i = 1, 9 do
    if i == 4 then a = "7" elseif i == 7 then a = B end
    s = s .. (a + B) .. tostring(yieldable) .. " "
  end
  return s
end)
hot("string first, coroutine", function ()
  local s = ""
  return coroutine.wrap(function ()
    for i = 1, 4 do
      s = s .. (A + "7") .. tostring(yieldable) .. ("7" + A) .. tostring(yieldable) .. " "
    end
    return s
  end)()
end)
local Y = setmetatable({}, {__add = function (a, b) return coroutine.yield("y") end})
hot("string first, yield", function ()
  return coroutine.wrap(function () return pcall(function () return "7" + Y end) end)() end)
-- each level counts twice
local n = 0
local R = setmetatable({}, {__add = function (a, b) n = n + 1; local r = "1" + b; return r end})
hot("string first, depth", function () n = 0
  local ok, e = pcall(function () return "1" + R end)
  return ok, (tostring(e):gsub("\n.*", "")), n end, 5)

-- userdata: files share a metatable
local U = getmetatable(io.stdout)
local index = U.__index
hot("userdata", function ()
  U.__add = function (a, b) return type(a) .. type(b) end
  U.__eq = function (a, b) return true end
  U.__lt = function (a, b) return a == io.stdout end
  U.__len = function (a) return 5 end
  U.__call = function (self, x) return x end
  U.__index = function (u, k) return index[k] or k end
  local u, v, s = io.stdout, io.stderr, ""
  for i = 1, 6 do
    if i == 4 then U.__eq = nil; U.__index = index; U.__len = nil end
    s = s .. str(u + v, u + 1, 1 + u, u == v, u ~= v, u == u, u < v, v < u, u(i), type(u.write), u.foo,
                 pcall(function () return #u end)) .. "\n"
  end
  U.__add, U.__eq, U.__lt, U.__len, U.__call, U.__index = nil, nil, nil, nil, nil, index
  return s
end)

-- metamethods called by library functions: not yieldable, named by nobody
local seen
local L = {__index = function (t, k) seen = debug.traceback("i"); yieldable = coroutine.isyieldable()
    if k <= 4 then return tostring(k) end end,
  __lt = function (a, b) seen = debug.traceback("lt"); return a[1] < b[1] end,
  __len = function () seen = debug.traceback("len"); return 4 end,
  __newindex = function (t, k, v) seen = debug.traceback("n"); rawset(t, k, v) end,
  __tostring = function () seen = debug.traceback("s"); return "S" end,
  __call = function (self, a, b) seen = debug.traceback("c"); return a and b and a < b or "C" end}
local function lib (name, f)
  hot(name, function ()
    return coroutine.wrap(function ()
      local r
      for i = 1, 4 do seen, yieldable = nil, nil; r = str(f(setmetatable({}, L))) end
      return r, yieldable, seen
    end)()
  end, 30)
end
lib("concat", function (t) return table.concat(t, ",", 1, 4) end)
lib("unpack", function (t) return table.unpack(t, 1, 3) end)
lib("unpack len", function (t) return table.unpack(t) end)
lib("insert", function (t) table.insert(t, 9); return rawget(t, 5) end)
lib("ipairs", function (t) local s = "" for i, v in ipairs(t) do s = s .. i .. v end return s end)
lib("tostring", function (t) return tostring(t), string.format("%s", t) end)
lib("select", function (t) return select("#", t[1], t[2]) end)
lib("sort lt", function (t)
  local a = {}
  for i = 1, 4 do a[i] = setmetatable({5 - i}, L) end
  table.sort(a)
  return a[1][1], a[4][1]
end)
lib("gsub index", function (t) return (("1 2 9"):gsub("%d", setmetatable({}, {__index = function (t, k)
  seen = debug.traceback("g"); return k ~= "9" and k .. k end}))) end)
lib("gsub error", function (t) return pcall(string.gsub, "ab", "%w", t) end)
lib("pcall", function (t) return pcall(t, 1, 2) end)
