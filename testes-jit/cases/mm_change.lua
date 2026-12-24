-- metamethods, metatables and methods that change while a loop uses them,
-- from outside, by the loop itself and by the metamethod that runs
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make, str = M.hot, M.forms, M.make, M.str

-- replaced, removed or given back by the metamethod itself, at one iteration
for _, form in ipairs(forms) do
  local mt, n, how
  local o, p
  local ismethod = form.name == "selfkey"
  local function ret (v) if ismethod then return function () return v end end return v end
  local function new (a, b) n = n + 1; return ret(n * 100) end
  local function mm (a, b)
    n = n + 1
    if n == 4 then
      if how == 1 then mt[form.ev] = new
      elseif how == 2 then mt[form.ev] = nil
      elseif how == 3 then setmetatable(o, {[form.ev] = new}); setmetatable(p, getmetatable(o))
      elseif how == 4 then setmetatable(o, nil); setmetatable(p, nil)
      elseif how == 5 then rawset(mt, form.ev, new)
      elseif how == 6 then mt[form.ev] = setmetatable({}, {__call = function (self, a) return new(a) end})
      elseif how == 7 then mt[form.ev] = function (...) n = n + 1; return ret(select("#", ...)) end
      elseif how == 8 then for i = 1, 40 do mt["k" .. i] = i end   -- the metatable grows
      elseif how == 9 then debug.setmetatable(o, {[form.ev] = false})
      end
    end
    return ret(n)
  end
  for h = 1, 9 do
    local f
    hot(form.name .. "." .. h, function (it)
      n, how = 0, it > 6 and h or 0
      mt = {}
      mt[form.ev] = mm
      o, p = setmetatable({}, mt), setmetatable({}, mt)
      f = make(form, o, p)
      f(3); n = 0
      return f(8), n
    end, 12)
  end
end

-- methods found by an '__index' function, then shadowed in the object
local C = {}
function C.get (self, i) return i end
function C.other (self, i) return -i end
local calls
local mt = {__index = function (t, k) calls = calls + 1; return C[k] end}
local function use (o, n, at, act)
  local s = 0
  for i = 1, n do
    if i == at then act(o) end
    s = s * 2 + o:get(i)
  end
  return s
end
local acts = {
  none = function () end,
  shadow = function (o) o.get = C.other end,
  raw = function (o) rawset(o, "get", C.other) end,
  shadowfalse = function (o) o.get = false end,
  class = function () C.get = C.other end,
  classnil = function () C.get = nil end,
  mt = function (o) setmetatable(o, {__index = {get = C.other}}) end,
  index = function (o) mt.__index = C end,
  indexfn = function (o) mt.__index = function (t, k) return C.other end end,
  nomt = function (o) setmetatable(o, nil) end,
  callable = function (o) o.get = setmetatable({}, {__call = function (f, self, i) return i * 3 end}) end,
}
local fn, get = mt.__index, C.get
for _, a in ipairs{"none", "shadow", "raw", "shadowfalse", "class", "classnil", "mt", "index",
                   "indexfn", "nomt", "callable"} do
  hot("method " .. a, function (it)
    calls = 0
    mt.__index, C.get = fn, get
    local o = setmetatable({}, mt)
    use(o, 5, 0)
    return use(o, 10, it > 30 and 6 or 0, acts[a]), calls
  end)
end
mt.__index, C.get = fn, get
-- shadowed, then the key removed again: '__index' answers once more
hot("method unshadow", function ()
  calls = 0
  local o = setmetatable({}, mt)
  local s = ""
  for i = 1, 12 do
    if i == 4 then o.get = C.other elseif i == 8 then o.get = nil end
    s = s .. o:get(i) .. " "
  end
  return s, calls
end)
-- the '__index' function itself stores the method in the object
local memo = {__index = function (t, k) calls = calls + 1; local v = C[k]; rawset(t, k, v); return v end}
hot("method memo", function ()
  calls = 0
  local s = 0
  for j = 1, 4 do
    local o = setmetatable({}, memo)
    for i = 1, 5 do s = s + o:get(i) + o.get(o, i) end
  end
  return s, calls
end)

-- a metamethod added when its absence is known (the flags of the metatable)
hot("absent, added", function ()
  local mt = {}
  local o, p = setmetatable({}, mt), setmetatable({}, mt)
  local s = ""
  for i = 1, 9 do
    if i == 4 then mt.__index = function (t, k) return k end end
    if i == 5 then rawset(mt, "__eq", function () return true end) end
    if i == 6 then mt.__len = function () return 77 end end
    if i == 8 then mt.__index = nil; mt.__eq = nil; mt.__len = nil end
    s = s .. str(o.x, o == p, #o) .. ";"
  end
  return s
end)

-- the types of operands change: other class, number, string, no metatable
local function class (n) return setmetatable({}, {__add = function (a, b) return n end,
  __lt = function () return n % 2 == 0 end, __index = function () return n end}) end
local objs = {class(1), class(1), class(1), class(2), 5, class(3), 2.5, class(4), "7", class(5)}
hot("polymorphic", function ()
  local s = ""
  for i = 1, #objs do
    local a, b = objs[i], objs[#objs + 1 - i]
    s = s .. str(pcall(function () return a + b end)):gsub("table", "T") .. " "
    s = s .. str(a + objs[1], objs[4] + a) .. ";"
  end
  return s
end)
-- metatables of basic types
hot("basic types", function (it)
  local s = ""
  for i = 1, 8 do
    if i == 3 then
      debug.setmetatable(0, {__index = function (n, k) return n + (type(k) == "number" and k or 0) end,
        __call = function (n, a) return n * a end, __len = function (n) return n end,
        __concat = function () return "never" end})
      debug.setmetatable(nil, {__add = function (a, b) return "nil+" end, __index = function () return "nix" end})
      debug.setmetatable(print, {__index = function (f, k) return k end, __unm = function () return "-f" end})
    elseif i == 6 then
      debug.setmetatable(0, nil); debug.setmetatable(nil, nil); debug.setmetatable(print, nil)
    end
    local u
    for _, f in ipairs{function () return i.x end, function () return (i)(2) end, function () return #i end,
      function () return i .. "" end, function () return u + 1 end, function () return u.x end,
      function () return print.z end, function () return -print end, function () return ("x").len end} do
      s = s .. str(pcall(f)) .. ";"
    end
    s = s .. "\n"
  end
  return s
end, 20)

-- chains of '__index': tables, then a function; what it gets and its changes
hot("chain", function ()
  local log = ""
  local A = setmetatable({a = 1}, {__index = function (t, k) log = log .. (rawget(t, "id") or "?") .. k .. " "; return k .. "!" end})
  A.id = "A"
  local B = setmetatable({b = 2, id = "B"}, {__index = A})
  local D = setmetatable({d = 3, id = "D"}, {__index = B})
  local s = ""
  for i = 1, 8 do
    if i == 5 then A.z = "found" elseif i == 7 then getmetatable(B).__index = function (t, k) return rawget(t, "id") .. "fn" end end
    s = s .. str(D.a, D.b, D.d, D.z, D[i]) .. ";"
  end
  return s, log
end)
