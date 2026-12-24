-- decide: inlined: compiled 66,
-- fields of tables with a hash part of one node, whose place is that of an inline
-- cache that saw nothing but for a mark

local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "table" or tostring(t[i]) end
  return table.concat(t, " ")
end

local src = [[
local cfg, objs, at, change, n = ...
local s = 0
for i = 1, n or 100 do
  local o = objs[i % #objs + 1]
  s = s + cfg.scale + o.v
  o.v = o.v + 1
  if i == at then change(cfg, objs) end
end
return s, cfg.scale, objs[1].v]]
local changes = {
  none = function () end,
  float = function (c, o) c.scale = 0.5; o[2].v = 1.5 end,
  string = function (c, o) c.scale = "7" end,
  absent = function (c) c.scale = nil end,
  other = function (c) c.scale = nil; c.size = 3 end,          -- another key in the node
  otherobj = function (c, o) o[1].v = nil; o[1].w = 3 end,
  empty = function (c, o) o[2] = {} end,
  more = function (c, o) c.a = 1; o[1].b = 1; o[1].c = 2 end,  -- larger parts
  inherit = function (c) c.scale = nil; setmetatable(c, {__index = {scale = 4}}) end,
  func = function (c) c.scale = nil; setmetatable(c, {__index = function (_, k) return #k end}) end,
  notable = function (c, o) o[1] = 12 end,
  newindex = function (c, o) o[1].v = nil; setmetatable(o[1], {__index = {v = 2}, __newindex = function () end}) end,
}
local names = {}
for k in pairs(changes) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  for _, at in ipairs {1, 40, 90} do
    local f = load(src, "=src")
    f({scale = 2}, {{v = 1}, {v = 2}}, 0); f({scale = 2}, {{v = 1}, {v = 2}}, 0)
    deep(9)
    print(k, at, show(pcall(f, {scale = 2}, {{v = 1}, {v = 2}}, at, changes[k])))
    print("", show(pcall(f, {scale = 3}, {{v = 1}}, 0)))
  end
end

-- a mix with tables of more nodes and without any, from the start
do
  local f = load(src, "=src")
  local big = {v = 1, w = 2, x = 3, y = 4}
  print(show(f({scale = 1}, {{v = 1}, big}, 0)), show(f({scale = 1, x = 1}, {big, {v = 1}}, 0)))
  print(show(pcall(f, {scale = 1}, {{v = 1}, {}}, 0)))
  print(show(f({scale = 1}, {{v = 1}}, 0)))
end

-- inlined functions, upvalues, methods and classes with one field; globals
do
  local C = {}; C.__index = C                                 -- (two nodes)
  local M = {get = function (o) return o.v end}
  local mt = {__index = M}
  local function make () local k = {scale = 2} return function (x) return x + k.scale end, k end
  local f, k = make()
  local function run (n, at, ch)
    local o, s = setmetatable({v = 3}, mt), 0
    for i = 1, n do
      s = s + f(i) + o:get()
      if i == at then ch(o) end
    end
    return s
  end
  print(run(100, 0), run(100, 0))
  print(run(100, 50, function (o) o.v = 0.5 end))
  print(run(100, 50, function () k.scale = nil; k.scale = 9 end))
  print(run(100, 50, function () M.get = function () return 1 end end))
  print(run(100, 50, function () mt.__index = {get = function (o) return -o.v end} end))
  print(run(100, 50, function (o) o.get = function () return 1000 end end))
  print(show(pcall(run, 100, 50, function () mt.__index = nil end)))
end
