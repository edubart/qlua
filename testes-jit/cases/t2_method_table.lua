-- Methods of objects of several classes: regions keep what each metatable leads
-- to in a table of the state ('JitMethod', ljit_emit.h; 'tm_SELF', ljit_s_tm.c).
local function call (t, n, ...)            -- (each call sees all of 't' in turn)
  local s = {}
  for i = 1, n do s[#s + 1] = tostring(t[i % #t + 1]:get(...)) end
  return table.concat(s, " ")
end
-- too large to be inlined, so that the method is looked up
local long = {}
for i = 1, 120 do long[i] = "s = s * 3 % 1000 + " .. i end
long = "local s = 0 " .. table.concat(long, " ")
local function method (name)
  return load("return function (self) " .. long .. " return '" .. name .. "' .. s end")()
end
local function class (parent, name)
  local C = setmetatable({name = name}, parent)
  C.__index = C
  if name then C.get = method(name) end
  return C
end
local function show (...)
  print(select("#", ...), ...)
end

local A, B = class(nil, "A"), class(nil, "B")
local A1 = class(A); local A2 = class(A1)          -- parents have the method
local own = {get = method("own")}                  -- the object itself has it
local cfn = setmetatable({}, {__index = {get = rawlen}})   -- a C function
local objs = {}
for _, C in ipairs{A, B, A1, A2} do objs[#objs + 1] = setmetatable({x = 1}, C) end
objs[#objs + 1] = own; objs[#objs + 1] = cfn
string.get = method("str")                         -- strings, too
objs[#objs + 1] = "s"; objs[#objs + 1] = ("long"):rep(20)
getmetatable(io.stdout).__index.get = method("file")        -- userdata
objs[#objs + 1] = io.stdout
-- a table with the metatable of strings
objs[#objs + 1] = setmetatable({}, getmetatable(""))
for _ = 1, 40 do call(objs, 60) end
print(call(objs, 18))

-- what a class, a parent or strings have changes
local changes = {
  function () B.get = method("B2") end,
  function () A.get = method("A2") end,
  function () A1.get = method("new in A1") end,    -- (a key that was absent)
  function () A1.get = nil end,
  function () setmetatable(A2, B) end,             -- another parent
  function () setmetatable(A2, A1) end,
  function () string.get = string.len end,
  function () string.get = string.upper end,
  function () string.get = nil; string.get = method("str2") end,
  function () own.get = method("own2") end,
  function () own.get = nil; setmetatable(own, A) end,  -- (its key stays)
  function () own.get = method("own3") end,
  function () own.get = nil end,
  function () A1.get = method("A1") end,
  function () A1.get = nil end,
  function () getmetatable(cfn).__index = B end,
  function () getmetatable(cfn).__index = function () return A.get end end,
  function () getmetatable(cfn).__index = A2 end,
  function () B.get = rawlen end,
  function () B.get = setmetatable({}, {__call = function () return "called" end}) end,
  function () B.get = method("B3") end,
}
for _, f in ipairs(changes) do
  f()
  print(pcall(call, objs, 18))
end
for _ = 1, 3 do collectgarbage() end
print(call(objs, 18))

-- the string functions: a C function by the same way
do
  local function up (t, n)
    local s = 0
    for i = 1, n do s = s + #t[i % #t + 1]:rep(i % 3) end
    return s
  end
  local X = {rep = function (_, n) return ("x"):rep(n) end}; X.__index = X
  local t = {"a", setmetatable({}, X), "bc", setmetatable({}, getmetatable("a"))}
  t[4].rep = X.rep
  for _ = 1, 50 do up(t, 60) end
  print(up(t, 60))
  t[4].rep = nil                                   -- a table to string.rep
  show(pcall(up, t, 60))
end

-- errors: no such method, no metatable, no '__index', nor a table there
for _, o in ipairs{setmetatable({}, class(nil)), {}, setmetatable({}, {}),
                   setmetatable({}, setmetatable({}, {__index = A})), 12, print} do
  local t = {objs[1], o}
  show(pcall(call, t, 2))
end
debug.setmetatable(12, B)
print(call({12, objs[1]}, 4)); debug.setmetatable(12, nil)
getmetatable("").__index = nil
show(pcall(call, {"s", "t"}, 2))
getmetatable("").__index = A                       -- another table for strings
print(call({"s", "t"}, 2))
getmetatable("").__index = string

-- names and metatables whose places in that table are the same: many of both
-- (points t2.method.mt and t2.method.key)
do
  local NAMES, CLASSES = 240, 120
  local names, t, f = {}, {}, {}
  for i = 1, NAMES do names[i] = "a_name_that_takes_some_memory_" .. i end
  for i = 1, NAMES, 40 do                -- (loops that are not too large)
    local src = {"local t, s = ... for i = 1, #t do local o = t[i] "}
    for j = i, i + 39 do
      src[#src + 1] = "s = (s * 3 + o:" .. names[j] .. "()) % 1000003 "
    end
    f[#f + 1] = load(table.concat(src) .. "end return s")
  end
  for i = 1, CLASSES do
    local C = {}; C.__index = C
    -- (functions of their own for each class, so that none is inlined)
    local new = load("return function (v) return function () return v end end")()
    for j, n in ipairs(names) do C[n] = new(i * 100 + j) end
    t[i] = setmetatable({}, C)
  end
  local r = {}
  for i = 1, 40 do
    r[i] = 0
    for _, g in ipairs(f) do r[i] = g(t, r[i]) end
  end
  print(r[1], r[20], r[40])
end

-- full userdata: the metatable's table of methods, which changes, or is a function
do
  local u, w = io.tmpfile(), io.tmpfile()
  local old = getmetatable(u)
  local function g (o, n) local s = 0 for i = 1, n do s = s + (o[i % 2 + 1]:len2(i) or 7) end return s end
  local M = {__index = {len2 = function (_, i) return i end}}
  local function set (a, b) debug.setmetatable(u, a) debug.setmetatable(w, b) end
  local P = {__index = {len2 = rawlen}}          -- a C function, which fails for these
  local C = {__index = {len2 = io.type}}
  local function h (o, n) local s for i = 1, n do s = o[i % 2 + 1]:len2() end return s end
  set(old, old) old.__index.len2 = io.type print(h({u, w}, 100))
  set(C, old) print(h({u, w}, 101), h({u, w}, 100))
  set(M, M) print(g({u, w}, 100)) set(M, old) old.__index.len2 = function () return 1 end print(g({u, w}, 100))
  C.__index.len2 = tostring set(C, C) print((h({u, w}, 100):gsub("0x%x+", "@")))
  set(P, P) print(pcall(h, {u, w}, 3))
  M.__index = function (_, k) return function () return #k end end set(M, M) print(g({u, w}, 100))
  M.__index = nil print(pcall(g, {u, w}, 3)) set(nil, M) print(pcall(g, {w, u}, 3))
  old.__index.len2 = nil set(old, old) print(pcall(g, {u, w}, 3), io.type(u))
end
