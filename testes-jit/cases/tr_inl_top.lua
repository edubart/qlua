-- A store into a key whose value is nil leaves the table in the slot at the
-- running function's top, as luaV_finishset does.  In a callee inlined in a
-- region that slot is above the callee's frame, not above the region's.
local function put(t, v)
  local a, b, c, d = t.name, t.name, t.name, t.name
  t.x = v
  return a .. b .. c .. d
end
local function put2(t, v)
  local a, b, c = t.name, t.name, t.name
  t.x = v
  if a ~= b or b ~= c or a ~= "ab" then return "bad" end
  return c
end
local function run(n, f)
  local s, t = 0, {name = "ab", x = 1, y = 2}
  for i = 1, n do
    t.x = nil
    s = s + 1.5
    local r = put2(t, i)
    s = s + #r + t.x
  end
  return s
end
for r = 1, 5 do print(run(200)) end
local function run2(n)
  local out, t = {}, {name = "ab", x = 1, y = 2}
  local s = 0.5
  for i = 1, n do
    t.x = nil
    s = s + 1.5
    out[#out + 1] = put(t, i)
    s = s + t.x
  end
  return s, out[1], out[n]
end
for r = 1, 5 do print(run2(200)) end
-- (tables of two layouts: the store is the copy of tier 1's)
local function run3(n)
  local s, t1, t2 = 0, {name = "ab", x = 1}, {y = 1, x = 2, z = 3, name = "ab"}
  for i = 1, n do
    local t = i % 2 == 0 and t1 or t2
    t.x = nil
    s = s + 1.5
    local r = put2(t, i)
    s = s + #r + t.x
  end
  return s
end
for r = 1, 5 do print(run3(200)) end
