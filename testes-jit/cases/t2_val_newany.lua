-- fields of new tables whose values have any type, or are numbers of either type, are
-- read back (and written) once the table was stored (ISFRESH, TAGSEEN)
local C = {}
local vals = {1, 2.5, "x", {}, false, true, print, 7, 0.5}
local function show(v) return type(v) == "table" and "T" or type(v) == "function" and "F" or tostring(v) end
local function mix(n)
  local s, r, keep = 0, {}, {}
  for i = 1, n do
    local x = i
    if i % 3 == 0 then x = i * 0.5 end
    local t = {f = x, g = i}
    keep[i % 4 + 1] = t
    local y = t.f
    r[i] = y; s = s + y
  end
  return s, table.concat(r, " ")
end
local function any(n, a)
  local r, keep = {}, {}
  for i = 1, n do
    local t = setmetatable({f = a, g = i}, C)
    keep[i % 4 + 1] = t
    r[i] = show(t.f)
    t.f = i
    a = vals[i % 9 + 1]
  end
  return table.concat(r, " "), show(keep[1].f)
end
for k = 1, 5 do print(mix(20 * k)) print(any(20 * k, k)) end
for k = 1, 3 do print((mix(200 * k))) end

-- a value of any type is stored under a constant index, while other stores keep their
-- own index in a register
do
  local C = {}; C.__index = C; function C.get(o) return o.f end
  local function add(v) end
  local first = {1, 2.5, "x", {1}, false, true, nil, print, "yy", nil, nil, nil, 7, "", 0.0}
  local N = #first
  local objs = {}
  for i = 1, 5 do objs[i] = setmetatable({f = first[i], g = first[(i * 4) % N + 1], h = i}, C) end
  local function run(n, a, b, c, d)
    for i = 1, n do
      first[1] = objs[i % 5 + 1].f
      objs[i % 5 + 1] = setmetatable({f = b, g = d}, C)
      if i % 16 == 0 then add(a); add(b); add(c); add(d); add(o.f); add(o.g); add(up); up = nil end
    end
  end
  for k = 1, 4 do
    print(pcall(run, 30 * k, first[k], first[k + 3], k, nil))
    for i = 1, 5 do local v = objs[i]; io.write(type(v), " ", v and type(rawget(v, "f")) or "-", "; ") end
    print()
  end
end
