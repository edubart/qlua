-- tier 2: loops over 'pairs' that store a new item in every turn.  The region
-- would be left each time; a version of it gives the store to the code of tier
-- 1 and goes on (point t2.set.leave: about 14000 entries instead of 4100, as
-- the hash seed decides).
-- decide: entries 4
local function copy (t)
  local r, n = {}, 0
  for k, v in pairs(t) do r[k] = v; n = n + 1 end
  return r, n
end
local function invert (t)
  local r, s = {}, 0
  for k, v in pairs(t) do r[v] = k; s = s + #k end
  return r, s
end
local function halves (t, r)  -- floats, from a register
  local s = 0.0
  for k, v in pairs(t) do local h = v * 0.5; r[k] = h; s = s + h end
  return s
end
local function set (t, r)
  for k in pairs(t) do r[k] = true end
  return r
end
local function sorted (t)
  local l = {}
  for k, v in pairs(t) do l[#l + 1] = tostring(k) .. "=" .. tostring(v) end
  table.sort(l)
  return table.concat(l, " ")
end

local names, nums = {}, {}
for i = 1, 40 do names["k" .. i] = i; nums[i * 3] = i end
for r = 1, 60 do
  local a, n = copy(names)
  local b, s = invert(names)
  local c, d = {}, {}
  local x = halves(names, c) + halves(nums, d)
  local e = set(nums, set(names, {}))
  if r > 58 then
    print(n, s, x, sorted(a)); print(sorted(b)); print(sorted(c))
    print(sorted(d)); print(sorted(e))
  end
end

-- the same loops with tables that answer by '__newindex': a function that
-- counts, changes what is traversed (only items that exist), collects, raises.
-- (Nothing here depends on the order of the items.)
local log, stop = 0
local mt = {__newindex = function (t, k, v)
  log = log + 1
  if k == stop then error("full", 0) end
  if #k == 2 then names[k] = names[k] + 1 end
  if log % 50 == 0 then collectgarbage() end
  rawset(t, k, v)
end}
for r = 1, 30 do
  print(pcall(halves, names, setmetatable({}, mt)))
end
print(sorted(names), log)
stop = "k21"
for r = 1, 3 do print(pcall(halves, names, setmetatable({}, mt))) end

-- items removed on the way, and a store to the traversed table itself
local function drop (t, r)
  for k, v in pairs(t) do
    r[v] = true
    if v % 3 == 0 then t[k] = nil else t[k] = v + 1 end
  end
end
for r = 1, 8 do
  local t = copy(names)
  local u = {}
  for i = 1, 5 do drop(t, u) end
  if r > 6 then print(sorted(t)); print(sorted(set(u, {}))) end
end
print(pcall(function ()  -- a key that is no key
  local r = {}
  for k, v in pairs(names) do r[k] = v; if k == "k9" then r[0/0] = v end end
end))
