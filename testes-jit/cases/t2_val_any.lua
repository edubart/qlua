-- Values of any type in the value compiler (VO_SLOTA, TY_WAYS): arguments, locals and
-- items that are passed on, stored, tested, compared or given to 'type', and get one
-- type only where that is asked for.
local function kind (v, c)
  local tv = type(v)
  if tv == "string" then c[1] = c[1] + #v
  elseif tv == "number" then c[2] = c[2] + v
  elseif tv == "boolean" then c[3] = c[3] + (v and 1 or 0)
  elseif tv == "table" then c[4] = c[4] + #v
  elseif tv == "userdata" then c[5] = c[5] + 1
  elseif v == nil then c[6] = c[6] + 1
  elseif tv == "thread" then c[7] = c[7] + 1
  else c[8] = c[8] + v(1) end
end
local long = string.rep("long", 20)
local vals = {"abc", 1, 2.5, true, false, {1, 2}, math.abs, 7, "x", {}, nil, 5, io.stdout,
              long, -0.0, coroutine.create(print), function (x) return x + 1 end}
do
  local c = {0, 0, 0, 0, 0, 0, 0, 0}
  for i = 1, 40 do for j = 1, 17 do kind(vals[j], c) end end
  print(table.concat(c, " "))
end

-- stored into items, fields that are there or new, and new tables; tests of the value
local keys = {"a", "b", "c", "d", "e"}
local function copy (n, vals, len, c)
  local out, rec, last = {}, {x = 0}, {}
  for i = 1, n do
    local v = vals[i % len + 1]
    out[i] = v
    rec.x = v
    rec[keys[i % 5 + 1]] = v
    local o = {name = "n", val = v, i = i}
    last = o
    local w = v or "none"
    if v then c[1] = c[1] + 1 end
    if v == nil then c[2] = c[2] + 1 end
    if v == true then c[3] = c[3] + 1 end
    if v == false then c[4] = c[4] + 1 end
    if v == "x" then c[5] = c[5] + 1 end
    if w == "none" then c[6] = c[6] + 1 end
    if type(o.val) == "number" then c[7] = c[7] + o.val end
  end
  return out, rec, last
end
local function show (v)
  local t = type(v)
  return t == "table" and #v or (t == "string" or t == "number" or t == "boolean") and
         tostring(v) or t
end
for r = 1, 12 do
  local c, s = {0, 0, 0, 0, 0, 0, 0}, {}
  local some = {"abc", 1, 2.5, true, false, {1, 2}, "x", long}
  local out, rec, last
  if r % 2 == 0 then out, rec, last = copy(80, vals, 17, c)
  else out, rec, last = copy(80, some, 8, c) end
  for i = 1, 80 do s[i] = show(out[i]) end
  for _, k in ipairs(keys) do s[#s + 1] = show(rec[k]) end
  if r > 10 then
    print(table.concat(s, " "), table.concat(c, " "), show(rec.x), show(last.val))
  end
end

-- a new table with such a value: nil adds no field
do
  local n, last = 0, nil
  local function new (v) return {a = 1, b = v, c = 2} end
  for i = 1, 300 do
    local v = i % 3
    if v == 0 then v = "s" elseif v == 2 then v = nil end
    if i < 100 then v = i % 2 == 0 and 1.5 or "s" end
    local o = new(v)
    for k in pairs(o) do n = n + #k end
    last = o
  end
  print(n, last.a, last.b, last.c)
end

-- through __newindex, and given on through several calls
do
  local log = {}
  local t = setmetatable({}, {__newindex = function (_, k, v) log[#log + 1] = show(v) end})
  local function put (k, v) t[k] = v end
  local function put2 (v) put("f", v); t.g = v end
  for i = 1, 60 do put2(vals[i % 10 + 1]) end
  print(#log, table.concat(log, " ", 1, 22))
end

-- items that change their type inside a loop that adds only the numbers; and a wrong type
do
  local t, s, m = {}, 0, 0
  for i = 1, 100 do t[i] = i % 4 == 0 and "q" or i % 4 == 1 and i or i % 4 == 2 and i / 2 or {i} end
  for r = 1, 20 do
    for i = 1, #t do
      local v = t[i]
      if type(v) == "number" then s = s + v elseif type(v) == "table" then m = m + v[1] end
    end
  end
  print(s, m)
  local function add (v) return v + 1 end
  local good = 0
  for i = 1, 200 do if pcall(add, vals[i % 10 + 1]) then good = good + 1 end end
  print(good, select(2, pcall(add, {})))
end

-- two ways with values of different types meet, and what follows needs one type
do
  local R = {}
  R.__index = R
  function R:next ()
    if self.spare then
      local g = self.spare
      self.spare = nil
      return g
    end
    self.n = self.n + 1
    self.spare = self.n % 50 == 49 and tostring(self.n) or self.n * 0.5
    return self.n % 40 == 39 and self.n or self.n * 0.25
  end
  function R:get (k)
    local o = self.t[k]
    if not o then o = {c = 0}; self.t[k] = o end
    return o
  end
  local r = setmetatable({n = 0, t = {}}, R)
  local s = 0
  for i = 1, 400 do
    s = s + 2 * r:next()
    local o = r:get("k" .. i % 7)
    o.c = o.c + i
  end
  print(s, r.n, r.t.k0.c, r.t.k6.c)
end
