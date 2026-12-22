-- collections inside metamethods: operands and temporaries stay alive as long
-- as in stock Lua, weak tables, finalizers of operands, stacks that move
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make = M.hot, M.forms, M.make
local collect = collectgarbage
collect("stop")   -- (only the collections asked for)

local function count (t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- every operation with a full collection in its metamethod
for _, form in ipairs(forms) do
  local mt = {}
  mt[form.ev] = function (a, b)
    collect()
    local c = {a, b}
    return form.name == "selfkey" and type or #c
  end
  local f = make(form, setmetatable({}, mt), setmetatable({}, mt))
  hot(form.name, function () return f(3) end, 12)
end

-- operands that only the operation refers to
local weak = setmetatable({}, {__mode = "k"})
local fin
local V = {}
V.__gc = function (o) fin = fin .. o.v .. " " end
local function new (v) local o = setmetatable({v = v}, V); weak[o] = v; return o end
V.__add = function (a, b)
  collect()
  local n = count(weak)
  local r = new(a.v + b.v)
  collect()
  return r
end
V.__mul = function (a, b) local v = a.v; a, b = nil, nil; collect(); return new(v * 2) end
V.__concat = function (a, b) collect(); return new((a.v or 0) + (b.v or 0)) end
V.__lt = function (a, b) collect(); return a.v < b.v end
hot("temporaries", function ()
  fin = ""
  local s = 0
  for i = 1, 3 do
    s = s + ((new(i) + new(10)) * new(5) + new(i)).v
    s = s + (new(1) .. new(2) .. new(3)).v
    if new(i) < new(2) then s = s + 0.5 end
  end
  collect(); collect()
  return s, count(weak), #fin
end, 20)

-- an object known only from a weak table: gone after a collection
local W = setmetatable({}, {__mode = "v"})
local G = setmetatable({}, {__index = function (t, k) collect(); return W[k] end})
hot("weak", function ()
  local s = ""
  for i = 1, 4 do
    W[i] = {}
    s = s .. type(G[i]) .. " "
    local keep = {}
    W[i] = keep
    s = s .. type(G[i]) .. " "
  end
  return s
end, 20)
-- a weak metatable: the metamethod is collected
hot("weak metatable", function ()
  local mt = setmetatable({__index = function (t, k) return k end}, {__mode = "v"})
  local o = setmetatable({}, mt)
  local s = o.x
  collect()
  return s, o.x
end, 20)
-- the metamethod removes the last reference to itself, then collects
hot("itself", function ()
  local mt = {}
  local o = setmetatable({}, mt)
  local s = 0
  for i = 1, 6 do
    local up = {i}
    mt.__add = function (a, b) mt.__add = nil; collect(); return up[1] + b end
    s = s + (o + 10)
  end
  return s
end, 20)

-- finalizers that run inside a metamethod and use metamethods, or fail
hot("finalizer", function ()
  local log = ""
  local O = setmetatable({}, {__add = function (a, b)
    setmetatable({}, {__gc = function ()
      local i = debug.getinfo(1, "n")
      log = log .. tostring(i.name) .. "/" .. i.namewhat .. " "; local _ = a.x end})
    collect()
    return b
  end, __index = function (t, k) log = log .. k .. " "; return 1 end})
  local s = 0
  for i = 1, 4 do s = s + (O + i) end
  return s, log
end, 20)

-- the stack moves inside the metamethod (it grows, and a collection shrinks it)
local function grow (n) if n == 0 then return 0 end return 1 + grow(n - 1) end
local S = setmetatable({}, {
  __index = function (t, k) return grow(k == "far" and 5000 or 50) end,
  __add = function (a, b) grow(3000); collect(); return b end,
  __lt = function (a, b) grow(3000); return true end,
  __concat = function (a, b) grow(3000); return type(a) == "table" and b or a end,
  __call = function (self, ...) grow(3000); return ... end})
local function moves (s, n)
  local x, y = 0, 0.5
  for i = 1, n do
    x = x + s.far
    y = y * 0.5 + (s + i)
    if s < s then x = x + 1 end
    local a, b = s(i, y)
    x = x + a + b + #("ab" .. s .. "cd")
  end
  return x, y
end
hot("stack", function () return coroutine.wrap(moves)(S, 4) end, 20)
hot("stack main", function () return moves(S, 4) end, 20)

-- emergency of memory in generational mode: objects made by operators
collect("generational")
local P = {}
P.__index = P
P.__add = function (a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y}, P) end
P.__mul = function (a, k) return setmetatable({x = a.x * k, y = a.y * k}, P) end
P.__eq = function (a, b) return a.x == b.x and a.y == b.y end
hot("generational", function ()
  local p = setmetatable({x = 0, y = 0.5}, P)
  local q = setmetatable({x = 1, y = 0.25}, P)
  for i = 1, 300 do
    p = (p + q) * 0.5 + q
    if i % 100 == 0 then collect("step") end
  end
  return p.x, p.y, p == q, p == p + q * 0
end, 10)
collect("incremental")
