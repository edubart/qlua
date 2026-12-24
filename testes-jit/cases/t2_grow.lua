-- tier 2: stores that leave the fast path of a region: the key asize+1
-- (the table grows), a key already in the hash part, a __newindex
-- metatable (also one added in the middle of the loop), keys past asize+1.
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end

local child = [==[
local function grow(n)        -- fresh tables, appends: growth deopts
  local t = {}
  for i = 1, n do t[i] = i * 2 end
  return t
end
local function inhash(t)      -- key asize+1 already in the hash part
  for i = 1, 3 do t[1] = i end
  return t[1]
end
local function newindex(n)    -- key asize+1, absent, but __newindex
  local log = 0
  local t = setmetatable({}, {__newindex = function(t, k, v) log = log + v end})
  for i = 1, n do t[1] = i end
  return log
end
local function holes(n)       -- keys past asize+1: counted
  local t = {}
  for i = 1, n do t[3 * i] = i end
  return t[3 * n]
end
local s = 0
for r = 1, 300 do
  s = s + #grow(100) + inhash({[1] = 0}) + newindex(40) + holes(40)
end
return s
]==]

P(assert(load(child))())
local function shared(n, addmt)   -- a metatable added in the middle of the loop
  local t, log = {}, {}
  for i = 1, n do
    t[i] = i + 0.5
    if i == addmt then
      setmetatable(t, {__newindex = function(t, k, v) log[#log + 1] = k; rawset(t, k, v * 2) end})
    end
  end
  return #log, t[n], t[addmt + 1], math.type(t[n])
end
for r = 1, 3 do P(shared(50, 20), shared(10, 1), shared(70, 64)) end
local function holes2(n, step)    -- holes, then into the hash part
  local t = {1, 2, 3}
  for i = 1, n do t[3 + step * i] = i end
  local c = 0
  for k = 1, 3 + step * n do if t[k] then c = c + 1 end end
  return c, t[3 + step * n]
end
for r = 1, 3 do P(holes2(30, 1), holes2(30, 2), holes2(5, 7)) end

print(table.concat(out, "\n"))

-- the array of a table grows while a loop has its address in
-- a register (t2.grow.arr):
-- x and y are the same table
local function add(x, y, n, k)
  local s = 0
  for i = 1, n do s = s + x[i] * 0.5; y[k + i] = s + 0.25; s = s + x[i] end
  return s
end
for r = 1, 200 do
  local t = {1.5, 2.5, 3.5, 4.5}
  local u = {1.5, 2.5, 3.5, 4.5}
  add(t, u, 4, 4); add(t, {}, 4, 0)
end
for n = 1, 9 do
  local t = {} for i = 1, n do t[i] = i + 0.5 end
  print(add(t, t, n, n), #t, t[#t])
end

-- the named part of an object stays when its list grows; with other keys it is put
-- in again, as the library does it (the order of 'next')
local function order (t, names)
  local s = {}
  for k in next, t do if type(k) ~= "number" or k ~= k // 1 or k < 1 then s[#s + 1] = tostring(k) end end
  if names then table.sort(s) end  -- (their order depends on the hash seed)
  return table.concat(s, " ")
end
local function fill (o, n) for i = 1, n do o[i] = i end end
local function sums (o, n)
  local s = 0
  for i = 1, n do s = s + o.x; o[i] = i; s = s + o.y * 3 + o.x end
  return s
end
local names, bad, total = {}, 0, 0
for i = 1, 24 do names[i] = "key" .. i * i end
local src = {}
for i = 1, 17 do src[i] = i end
for r = 1, 300 do
  local a, b, c, d = names[r % 24 + 1], names[r * 7 % 23 + 1], r * 0.5 + 0.25, -r
  if a == b then b = true end
  local two, two2 = {[a] = 1, [b] = 2}, {[a] = 1, [b] = 2}
  local four, four2 = {[a] = 1, [b] = 2, [c] = 3, [d] = 4}, {[a] = 1, [b] = 2, [c] = 3, [d] = 4}
  fill(two, r % 17 + 1); table.move(src, 1, r % 17 + 1, 1, two2)
  fill(four, r % 17 + 1); table.move(src, 1, r % 17 + 1, 1, four2)
  if order(two, true) ~= order(two2, true) or order(four) ~= order(four2) then bad = bad + 1 end
  total = total + sums({x = r, y = 1}, 9) + sums({y = r, x = 1}, 9) +
          sums({x = r, y = 1, [a] = 0, [b] = 1}, 5) + four[a] + four[b] * 2 + four[c] + two[a]
end
print(bad, total)

-- the same where a loop knows the place of a field, of 'p', and 'o' is that table
-- (as many pairs of names as it takes for some to collide)
local w = 0
for i = 1, 40 do
  local new, f = load(([[
  local function new (...) return {f = 1, g = 2, ...} end
  local function f (o, p, n)
    local s = 0
    for j = 1, n do s = s + o.f + o.g * 3; o[j] = j; p.f = j; p.g = j + 1; s = s + o.g * 5 + o.f * 7 end
    return s
  end
  return new, f]]):gsub("%f[%w][fg]%f[%W]", {f = "f" .. i, g = "g" .. i * 3}))()
  for r = 1, 100 do f(new(0, 0, 0, 0), new(), 4) f(new(), new(), 3) end
  local x = new()
  if f(x, x, 9) ~= 760 or x["f" .. i] ~= 9 or x["g" .. i * 3] ~= 10 then w = w + 1 end
end
print(w)
