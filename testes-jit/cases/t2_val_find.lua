-- fields of tables whose nodes differ, found once and loaded from there ('vfound')
local function shape (k, v, i)  -- the fields in several orders and sizes
  local o = {}
  if i % 3 == 0 then o.key = k; o.left = v; o.w = i
  elseif i % 3 == 1 then o.w = i; o.right = i; o.key = k; o.left = v
  else o.left = v; o.x1 = 1; o.x2 = 2; o.x3 = 3; o.key = k; o.w = i end
  return o
end

local function run (name, f, ...)
  print(name, pcall(f, ...))
end

-- each check has a function of its own
local function hot (body, make, late)
  local f = load("local ts, n = ... local s, last = 0.0 for i = 1, n do local o = ts[(i - 1) % #ts + 1] " ..
                 body .. " end return s, last")
  local ts = {}
  for i = 1, 7 do ts[i] = make(i) end
  for _ = 1, 4 do f(ts, 60) end
  local s, last = f(ts, 60)
  late(ts)
  local s2, last2 = f(ts, 61)
  return s, type(last), s2, type(last2) == "table" and "table" or last2
end
local function none () end
local sum = "s = s * 0.5 + o.key + o.key "
local child = "local l = o.left if l then s = s * 0.5 + l.key else s = s + 1 end last = l "
local function int (i) return shape(i, nil, i) end
local function tree (i) return shape(i, i % 2 == 0 and {key = i} or nil, i) end

run("integers", hot, sum, int, none)
run("floats", hot, sum, function(i) return shape(i + 0.5, nil, i) end, none)
run("either number", hot, sum, function(i) return shape(i * 0.5, nil, i) end,
    function(ts) ts[3] = shape(7, nil, 4) end)
run("numbers, then a string", hot, "last = o.key " .. sum,
    function(i) return shape(i % 3 == 0 and i or i + 0.5, nil, i) end,
    function(ts) ts[3] = shape("7", nil, 4) end)
run("strings", hot, "last = o.key s = s + #o.key ", function(i) return shape("k" .. i, nil, i) end, none)
run("long strings", hot, "last = #o.key s = s + #o.key ",
    function(i) return shape(("k"):rep(i % 2 == 0 and 50 or 5), nil, i) end, none)
run("functions", hot, "s = s * 0.5 + o.key(i) ",
    function(i) return shape(function(x) return x + i end, nil, i) end, none)
run("children", hot, child, tree, none)
run("no child", hot, child, int, none)
-- another type, none, or one from a metatable comes later
run("a float", hot, sum, int, function(ts) ts[3] = shape(2.5, nil, 4) end)
run("a string", hot, sum, int, function(ts) ts[3] = shape("7", nil, 4) end)
run("absent", hot, "last = o.key s = s + (last or 1) ", int, function(ts) ts[2] = {w = 1} end)
run("inherited", hot, "last = o.key s = s + (last or 1) ", int,
    function(ts) ts[2] = setmetatable({w = 1}, {__index = {key = 9}}) end)
run("child of a class", hot, child, tree,
    function(ts) ts[1] = setmetatable(shape(1, nil, 1), {__index = {left = {key = 99}}}) end)
run("child of a function", hot, child, tree,
    function(ts) ts[1] = setmetatable(shape(1, nil, 1), {__index = function(_, k) return {key = #k} end}) end)
run("child no table", hot, child, tree, function(ts) ts[2] = shape(1, "text", 2) end)

-- objects of a class: what a field without a value inherits
do
  local Base = {} Base.__index = Base
  local Class = setmetatable({}, Base) Class.__index = Class
  local function node (i) return setmetatable(tree(i), Class) end
  run("no child in a class", hot, child, node, none)
  run("a class with a child", hot, child, node, function() Base.left = {key = 50} end)
  Base.left = nil
  run("another class", hot, child, node, function(ts)
    ts[1] = setmetatable(shape(1, nil, 1), {__index = setmetatable({}, {__index = {left = {key = 9}}})}) end)
  run("no table", hot, child, node, function(ts) ts[1] = shape(1, 5, 1) end)
end

-- methods of objects of one class with many layouts; then one with a method of its own,
-- another class, a new method in the class, none
do
  local function objects ()
    local Class = {add = function (o, x) return o.w + x end} Class.__index = Class
    local ts = {}
    for i = 1, 9 do
      local o = {w = i}
      for j = 1, i do o["f" .. j * i] = j end
      ts[i] = setmetatable(o, Class)
    end
    return ts, Class
  end
  local function calls (name, late, own)
    local f = load("local ts, n, late = ... local s = 0.0 for i = 1, n do local o = ts[(i - 1) % #ts + 1] " ..
                   "s = s * 0.5 + o:add(i) if i == late then late = ts.late(o) end end return s")
    local ts, Class = objects()
    ts.late = function () return 0 end
    for _ = 1, 8 do f(ts, 90, 0) end
    ts.late = function (o) late(ts, Class, o) return 0 end
    print(name, pcall(f, ts, 90, 31))
  end
  calls("methods", none)
  calls("an own method", function(ts) rawset(ts[7], "add", function(o, x) return -x end) end)
  calls("an own field", function(ts) ts[7].add = 5 end)
  calls("one of another class", function(ts)
    setmetatable(ts[5], {__index = {add = function(o, x) return x * 100 end}}) end)
  calls("a new method", function(_, C) C.add = function(o, x) return o.w - x end end)
  calls("no method", function(_, C) C.add = nil end)
  calls("no class", function(ts) setmetatable(ts[2], nil) end)
end

-- stores in between: by the node that was found, by another name for the table, a new key
local function store (body, ...)
  local f = load("local ts, n, k = ... local s = 0.0 for i = 1, n do local o, p = ts[(i - 1) % #ts + 1], ts[i % 2 + 1] " ..
                 body .. " end return s")
  local ts = {}
  for i = 1, 7 do ts[i] = tree(i) end
  local r
  for _ = 1, 5 do r = f(ts, 60, ...) end
  return r
end
run("the same", store, "s = s * 0.5 + o.key o.key = i s = s + o.key ")
run("either number stored", store, "s = s * 0.5 + o.key o.key = i * 0.5 s = s + o.key o.key = i s = s * 0.5 + o.key + o.key // 2 p.key = i + 0.5 s = s + o.key ")
run("either number by another name", store, "s = s * 0.5 + o.key p.key = i s = s + o.key p.key = i + 0.5 s = s + o.key // 1 ")
run("alias", store, "s = s * 0.5 + o.key p.key = i s = s + o.key ")
run("known node", store, "local q = {key = i, w = i} for j = 1, 2 do s = s * 0.5 + o.key q.key = j ts[1].key = q.key s = s + o.key + q.key end ")
run("by a variable", store, "s = s * 0.5 + o.key p[k] = i s = s + o.key ", "key")
run("taken away", store, "s = s * 0.5 + (o.left and 1 or 2) p.left = nil s = s + (o.left and 1 or 2) p.left = o ")
run("grows", store, "s = s * 0.5 + o.key p['n' .. i] = i s = s + o.key p['n' .. i] = nil ")

-- the value is read before the loop, its type is checked in there: other tags change
do
  local function f (o, a, n)
    local s = 0
    for i = 1, n do
      s = s + o.left.key
      if i % 2 == 0 then a.t = 5 else a.t = a end
    end
    return s
  end
  local a = {t = 5}
  for i = 1, 40 do f(tree(i % 7 * 2), a, 20) end
  run("in a loop", f, tree(4), a, 20)
  run("in a loop, a number", f, shape(1, 77, 5), a, 20)
end

-- a store makes an integer a float, or back, before it is read again
do
  local function f (o, p, n)
    local s = 0.0
    for i = 1, n do
      s = s * 0.5 + p.key
      o.key = i * 0.5
    end
    return s
  end
  local function new (i, k) return i % 2 == 0 and {key = k} or {w = 1, key = k} end
  for i = 1, 60 do f(new(2, i), new(i, i), 20) end
  for i = 1, 4 do local o = new(2, 7); print("another number", f(o, o, 9)) end
end

-- a tree whose nodes get their children in either order
local function insert (t, k)
  if not t then return {key = k, height = 1} end
  if k < t.key then t.left = insert(t.left, k) else t.right = insert(t.right, k) end
  local l, r = t.left and t.left.height or 0, t.right and t.right.height or 0
  t.height = (l > r and l or r) + 1
  return t
end
local function depth (root, k)
  local n, d = root, 0
  while n do
    if k == n.key then return d * 100 + n.height end
    d = d + 1
    n = k < n.key and n.left or n.right
  end
end
local root
for i = 1, 200 do root = insert(root, i * 37 % 211) end
local s = 0
for _ = 1, 3 do for i = 1, 200 do s = s + (depth(root, i) or 0) end end
print("tree", root.height, s)

-- items that are a table (a number) or nil, in the array part or not, and what comes later
do
  local function items (name, far, val, use, late)
    local f = load("local t, far, n = ... local s = 0.0 for i = 1, n do local v = t[i % 9 + far] " ..
                   "if v then " .. use .. " else s = s + 1 end end return s")
    local t = {}
    for i = 0, 8, 2 do t[i + far] = val(i) end
    for _ = 1, 6 do f(t, far, 60) end
    local s = f(t, far, 60)
    late(t, far)
    print(name, s, pcall(f, t, far, 61))
  end
  local function list (i) return {i, i * 2, i * 3} end
  local each = "for _, x in ipairs(v) do s = s * 0.5 + x end"
  for _, far in ipairs{1, 1000} do
    items("lists", far, list, each, none)
    items("lists, then more", far, list, each, function(t) t[far + 3] = {5.5, "6", 7} end)
    items("lists, then a string", far, list, "s = s * 0.5 + #v", function(t) t[far + 3] = "text" end)
    items("lists, then a number", far, list, "s = s * 0.5 + #v", function(t) t[far + 4] = 5 end)
    items("lists, then inherited", far, list, each,
          function(t) setmetatable(t, {__index = function(_, i) return {i} end}) end)
    items("numbers", far, function(i) return i + 0.5 end, "s = s * 0.5 + v", none)
    items("integers, then floats", far, function(i) return i end, "s = s * 0.5 + v",
          function(t) t[far + 3] = 2.5 end)
    items("integers, then true", far, function(i) return i end, "s = s * 0.5 + (v == true and 9 or v)",
          function(t) t[far + 3] = true end)
  end
end
