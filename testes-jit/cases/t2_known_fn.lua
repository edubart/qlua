-- Functions that regions know ('deffn', ljit_r_tr.c) are not in their slot
-- until something needs them there: a use as a value, an exit, a call that is
-- not inlined, or a place that another way reaches with another value

local sqrt, max = math.sqrt, math.max
root, most = sqrt, max  -- (globals: a second lookup in a turn is not made)
local C = {}; C.__index = C
function C.get (o, k) return o.x + k end
function C.push (o, k) o[#o + 1] = k; return o.x + k end
function C.fail (o, k) if k > 390 then return o.x + o.y end return o.x end
function C.who (o, k)  -- (the frame is made real: its function is asked for)
  if k % 97 == 0 then return debug.getinfo(1, "f").func == C.who end
  return true
end
local function new (x) return setmetatable({x = x}, C) end

local function run (name, f, ...)
  local r
  for _ = 1, 30 do r = table.pack(pcall(f, ...)) end
  for i = 1, r.n do r[i] = tostring(r[i]):gsub("0x%x+", "PTR") end
  print(name, table.concat(r, " ", 1, r.n))
end

-- used as a value: stored, compared, passed on, returned, in an upvalue
run("stored", function (n)
  local t, c = {}, 0
  for i = 1, n do
    local s = root(i) + most(i, 3)
    local f = root; s = s + f(i); t[i & 7] = f
    if t[i & 7] == sqrt and f ~= max then c = c + 1 end
  end
  return c, t[3] == sqrt
end, 400)
run("returned", function (n)
  local f
  for i = 1, n do local s = root(i); f = root; if s > 0 and f(i) > 19 then return f == sqrt, i end end
end, 400)
run("copied", function (n)
  local a, b, c = 0
  for i = 1, n do
    local s = root(i); local f = root; a = a + f(i) + s; b = f; c = b
    if i % 50 == 0 then b = nil end
  end
  return a, b, c == sqrt
end, 400)
run("captured", function (n)
  local g, c = nil, 0
  for i = 1, n do
    c = c + root(i); local f = root; c = c + f(i)
    if i % 40 == 0 then g = function () return f end end
    if g and g() == sqrt then c = c + 1 end
  end
  return c
end, 400)

-- one way has it, the other something else
run("two ways", function (n)
  local c, d = 0, 0
  for i = 1, n do
    local s, f = root(i) + most(i, 1)
    if i % 3 == 0 then f = root; s = s + f(i)
    elseif i % 3 == 1 then f = most; s = s + f(i, 7)
    else f = i end
    if f == sqrt then c = c + 1 elseif f == i then d = d + s end
  end
  return c, d
end, 400)
run("kept by the loop", function (n)
  local f, c = 0, 0
  for i = 1, n do
    if f == sqrt then c = c + 1 end
    c = c + root(i) // 1; f = root; c = c + f(4)
    if i % 5 == 0 then f = i end
  end
  return c
end, 400)
run("wrong use", function (n)
  local s = 0
  for i = 1, n do
    s = s + root(i); local f = root; s = s + f(i)
    if i == n then s = s + f end
  end
  return s
end, 400)

-- methods: exits and errors inside of what was inlined
run("methods", function (o, n)
  local s = 0
  for i = 1, n do s = s + o:get(i) + o:get(o:get(1)) end
  return s
end, new(3), 400)
run("error in it", function (o, n)
  local s = 0
  for i = 1, n do s = s + o:fail(i) end
  return s
end, new(3), 400)
run("another type", function (o, n)
  local s = 0
  for i = 1, n do
    s = s + o:get(i) + o:get(2)
    if i % 100 == 0 then o.x = o.x + 0.5 end
  end
  return s, o.x > 3
end, new(3), 400)
run("its function", function (o, n)
  local c = 0
  for i = 1, n do if o:who(i) then c = c + 1 end end
  return c
end, new(3), 400)
run("collected", function (o, n)
  local s = 0
  for i = 1, n do
    s = s + o:get(i)
    if i % 100 == 0 then collectgarbage() end
    s = s + math.sqrt(o:get(i)) // 1
  end
  return s
end, new(3), 400)
run("grows", function (n)  -- (the region goes on after its array has grown)
  local s = 0
  for i = 1, n do
    local o = i % 40 == 1 and new(i) or last
    last = o
    s = s + o:push(i)
    if i % 100 == 0 then last.x = i + 0.5 end
  end
  return s, #last, last[#last]
end, 400)

-- in the fields of a table that is only made when it has to be
run("field", function (n)
  local c, last = 0
  for i = 1, n do
    local s = root(i)
    local o = {f = root, x = i, m = most}
    if o.f(o.x) == s and o.m == max then c = c + 1 end
    if i % 60 == 0 then last = o end
  end
  return c, last.f == root, last.m == max, last.x
end, 400)
run("array", function (n)
  local c, last = 0
  for i = 1, n do
    local s = root(i) + most(i, 2)
    local o = {root, most, i}
    c = c + o[1](4) + o[2](1, 2)
    if i % 60 == 0 then last = o end
  end
  return c, last[1] == root, last[2] == max, last[3]
end, 400)
