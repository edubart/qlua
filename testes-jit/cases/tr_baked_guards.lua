-- regions: field accesses with a baked node offset (bget*/bset* of
-- ljit_s_tm.c): a table where that node holds another key, no value, or a
-- value of another type, and a smaller table, whose node array ends before
-- it.  Tables of two keys have two nodes, both taken: the baked one always
-- holds some key.  (With one node, offset 0, nothing is baked.)
local function str(v)
  if math.type(v) == "float" then return string.format("%.17g", v) end
  if type(v) == "table" then return "T" .. tostring(rawget(v, "id")) end
  return tostring(v)
end
local function P(name, ok, ...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = str(t[i]) end
  print(name, ok, table.concat(t, " "))
end
local def = setmetatable({}, {__index = function() return 40 end})
local put = {}
local mt = {__index = {x = 40}, __newindex = function(t, k, v) put[#put + 1] = str(v) end}

-- 'kind': the value read or written
local get, set = {}, {}
function get.num(arr, n, w)
  local s = w
  for i = 1, n do
    local o = arr[i]
    s = s * 0.5; s = s + (o.x or 7); s = s * 0.25; s = s + i; s = s + (o.x or 3)
  end
  return s
end
get.int = load([[local arr, n, w = ... local s = w
  for i = 1, n do
    local o = arr[i]
    s = s * 3; s = s ~ i; s = s + (o.x or 7); s = s & 0xffff; s = s + (o.x or 3)
  end
  return s]])
function get.any(arr, n, w)
  local s, h = w, 0
  for i = 1, n do
    local o = arr[i]
    s = s * 3; s = s ~ i; s = s & 0xffff; s = s + i * 5
    if o.x == "v" then h = h + i elseif o.x == nil then h = h - 1 elseif o.x then h = h ~ i end
  end
  return s, h
end
function get.tab(arr, n, w)
  local s = w
  for i = 1, n do
    local o = arr[i]
    s = s * 3; s = s ~ i; s = s & 0xffff; s = s + o.x.id; s = s + o.x.id * 2
  end
  return s
end
function set.num(arr, n, w)
  local s = w
  for i = 1, n do
    local o = arr[i]
    s = s * 0.5; s = s + 1.25; s = s * 0.75; s = s + i; o.x = s; s = s - 1.0
  end
  return s
end
set.int = load([[local arr, n, w = ... local s = w
  for i = 1, n do
    local o = arr[i]
    s = s * 3; s = s ~ i; s = s & 0xffff; o.x = s; s = s + 1; s = s * 5
  end
  return s]])
function set.any(arr, n, w)
  local s, v = w, "v"
  for i = 1, n do
    local o = arr[i]
    s = s * 3; s = s ~ i; s = s & 0xffff; s = s + i * 5; o.x = v
    if s & 7 == 0 then v = v == "v" and "u" or "v" end
  end
  return s
end

local xaddr = tonumber((string.format("%p", "x"):gsub("^0x", "")), 16)   -- the bits of the key "x"
local val = {num = 1.5, int = 3, any = "v", tab = {id = 5}}
local function mk(n, f) local t = {} for i = 1, n do t[i] = f(i) end return t end
local function dump(arr)              -- the fields after a loop of stores
  local h = {}
  for i = 45, 60 do
    local o = arr[i]
    h[#h + 1] = str(rawget(o, "x")) .. "/" .. str(rawget(o, "y")) .. "/" .. str(rawget(o, "p"))
  end
  return table.concat(h, " ")
end
for _, tab in ipairs{get, set} do
  for _, kind in ipairs{"num", "int", "any", "tab"} do
    local f, v = tab[kind], val[kind]
    if f then
      local name = (tab == get and "get." or "set.") .. kind
      local w = kind == "num" and 0.5 or 1
      local function good() return {x = v, y = v} end
      local function mix(g) return mk(100, function(i) return i < 50 and good() or g(i) end) end
      for r = 1, 5 do P(name, pcall(f, mk(100, good), 100, w)) end
      local bad = {
        key = function() return {p = v, y = v} end,    -- another key there
        addr = function() return {[xaddr] = v, y = v} end,  -- an integer key
        novalue = function() local o = {x = v, y = v} o.x = nil return o end,
        nokeys = function() return {} end,
        mtkey = function() return setmetatable({p = v, y = v}, mt) end,
        mtnil = function() local o = {x = v, y = v} o.x = nil return setmetatable(o, mt) end,
        int = function(i) return {x = i, y = v} end, flt = function(i) return {x = i + 0.5, y = v} end,
        str = function() return {x = "8", y = v} end, bool = function() return {x = false, y = v} end,
        tab = function(i) return {x = {id = i}, y = v} end,
        larger = function() return {y = v, x = v, z = v, w = v} end,
      }
      local ks = {} for k in pairs(bad) do ks[#ks + 1] = k end table.sort(ks)
      for _, k in ipairs(ks) do
        local arr = mix(bad[k])
        put = {}
        P(name .. "." .. k, pcall(f, arr, 100, w))
        if tab == set then print(dump(arr), #put, put[1], put[#put]) end
      end
    end
  end
end

-- hot on full tables of 8 nodes (one function per key, so every offset is
-- used), then tables of one node: the baked place is past their array
local keys = {"a", "b", "c", "d", "e", "f", "g", "h"}
for _, k in ipairs(keys) do
  local rd = load(([[local arr, n = ... local s = 1
    for i = 1, n do
      local o = arr[i]
      s = s * 3; s = s ~ i; s = s + (o.K or 7); s = s & 0xffff; s = s + (o.K or 3)
    end return s]]):gsub("K", k))
  local wr = load(([[local arr, n = ... local s = 1
    for i = 1, n do
      local o = arr[i]
      s = s * 3; s = s ~ i; s = s & 0xffff; o.K = s; s = s + 1; s = s * 5
    end return s]]):gsub("K", k))
  local function full(i) return {a = i, b = i, c = i, d = i, e = i, f = i, g = i, h = i} end
  local function one(i) return {[k] = i * 7} end
  local function other(i) return {zz = i * 7} end
  for r = 1, 4 do P("full." .. k, pcall(rd, mk(100, full), 100)) pcall(wr, mk(100, full), 100) end
  P("one." .. k, pcall(rd, mk(100, one), 100))
  P("other." .. k, pcall(rd, mk(100, other), 100))
  local a, b = mk(100, one), mk(100, other)
  P("one=" .. k, pcall(wr, a, 100)) P("other=" .. k, pcall(wr, b, 100))
  local h = 0
  for i = 1, 100 do h = (h * 31 + a[i][k] * 3 + b[i][k] + b[i].zz) & 0xffffffff end
  print(h)
end
