-- regions: a store of a number into an item that was just read (or written)
-- looks at nothing: what ends this knowledge
local function show (t, n)
  local o = {}
  for i = 0, n do local v = rawget(t, i); o[#o + 1] = math.type(v) == "float" and string.format("%.14g", v) or tostring(v) end
  return table.concat(o, " ")
end
local function mk (n) local t = {}; for i = 1, n do t[i] = i * 1.5 end; return t end
local log
local function guard (t)  -- a table whose holes are seen
  return setmetatable(t, {__newindex = function (t, k, v) log[#log + 1] = k .. "=" .. tostring(v) end})
end
local function try (name, f, ...)
  for r = 1, 40 do log = {}; pcall(f, guard(mk(12)), guard(mk(12)), 8, ...) end
  local a, b = guard(mk(12)), guard(mk(12))
  log = {}
  local ok, e = pcall(f, a, b, 11, ...)
  print(name, ok, e, show(a, 14), "|", show(b, 14), "|", table.concat(log, " "))
end
-- the key changes between the load and the store
try("key", function (a, b, n)
  local s, i = 0.0, 1
  while i <= n do
    s = s + a[i]
    i = i + 3
    a[i] = s
  end
  return s
end)
try("keycopy", function (a, b, n)
  local s, i = 0.0, 1
  while i <= n do
    local j = i
    s = s + a[i] + a[j + 1]
    i = i + 2
    a[j] = s; a[i] = s; a[i + 1] = 0.5
  end
  return s
end)
-- a store of nil, through another name and from a variable
try("nil", function (a, b, n)
  local s, c = 0.0, a
  for r = 1, 3 do
    local i = 1
    while i <= n do
      s = s + a[i]
      if i == 9 then c[i] = nil end
      a[i] = s
      if a[i] == nil then a, c = b, b end
      i = i + 1
    end
  end
  return s
end)
local function some (i) if i ~= 9 then return i * 0.5 end end
try("nilvar", function (a, b, n)
  local s, c, x, y = 0.0, a, 2.5
  for r = 1, 3 do
    local i = 1
    while i <= n do
      s = s + a[i]
      if i == 9 then x = y end
      c[i] = x
      a[i] = s
      if a[i] == nil then a, c, x = b, b, 1.5 end
      i = i + 1
    end
  end
  return s
end)
-- the table changes
try("table", function (a, b, n)
  local s, i = 0.0, 1
  b[2] = nil; b[5] = nil; b[9] = nil
  while i <= n do
    s = s + a[i]
    a, b = b, a
    if a[i] ~= nil then s = s + 1 end
    a[i] = s
    if a[i] == nil then rawset(a, i, 0.25) end
    a, b = b, a
    i = i + 1
  end
  return s
end)
-- a constant or an object into the hash part: it is not in the array then
try("hash", function (a, b, n)
  local s, h = 0, {[100] = 1, [200] = 2, [300] = 3}
  for i = 100, 300, 100 do
    for r = 1, 2 do h[i] = 7; h[i] = r + s; s = s + h[i] end
  end
  return s
end)
-- the array grows, shrinks and is made anew by what is called
local grow = function (t, i) if i == 9 then for k = 13, 40 do rawset(t, k, k + 0.5) end end end
local shrink = function (t, i) if i == 9 then for k = 40, 2, -1 do t[k] = nil end; for k = 1, 9 do rawset(t, "x" .. k, k) end; rawset(t, 9, nil) end end
for _, f in ipairs{grow, shrink} do
  try("call", function (a, b, n, f)
    local s, i = 0.0, 1
    while i <= n do
      s = s + (a[i] or 1)
      f(a, i)
      a[i] = s; a[i + 1] = i
      i = i + 1
    end
    return s
  end, f)
end
-- types: an integer over a float and back, seen by the next typed load
try("types", function (a, b, n)
  local s = 0.0
  for i = 1, n do
    s = s + a[i]; a[i] = i; s = s + a[i]; a[i] = a[i] + 0.5; b[i] = a[i] // 1 | 0; a[i + 1] = b[i] + i
  end
  return s
end)
-- the item's own value is the key, or the table
try("self", function (a, b, n)
  local t, s = {2, 3, 4, 5, 6, 7, 8, 1}, 0
  local i = 1
  for r = 1, n do local j = t[i]; t[i] = r; i = j; if i < 1 or i > 7 then i = 1 end; s = s + t[i + 1]; t[i + 1] = i end
  return s .. show(t, 8)
end)
