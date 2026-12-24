-- a region that leaves at the 'return' of an inlined function, where branches
-- of 'a and b or c' meet: the frames of its callers need their functions
local G = {m = 2.5, k = 3}
local function get (t, k) return k == 'n' and 1 or G[k] end
local o = setmetatable({1.5}, {__index = get})

local function field (s) return s.m end
local function two (s) return field(s) end
local function add (s) s[1] = s[1] + 1; return s.m end
local function pick (a, b) return a and b or G.k end
local function viapick (a, b) return (pick(a, b)) end

local t = {}
for i = 1, 300 do t[1] = field(o) end
print(t[1])
for i = 1, 300 do t[2] = two(o) end
print(t[2])
for i = 1, 300 do t[3] = add(o) end
print(t[3], o[1])
for i = 1, 300 do t[4] = viapick(i % 3 == 0, i) end
print(t[4])

-- the value changes its type, and an error in the function
local function run (n)
  local r
  for i = 1, n do
    if i == 200 then G.m = "x" elseif i == 220 then G.m = nil
    elseif i == 240 then G.m = 7 end
    r = field(o); t[i % 4 + 1] = r
  end
  return r, t[1], t[2], t[3], t[4]
end
print(run(210)); G.m = 2.5
print(run(230)); G.m = 2.5
print(run(300)); G.m = 2.5

-- a traceback sees the frames
local names = {}
local h = setmetatable({}, {__index = function (t, k)
  return k == 'n' and 1 or (G[k] or select(2, debug.traceback():gsub("\n", "")))
end})
local function field2 (s) local r = s.m; return r end
for i = 1, 300 do
  if i == 290 then G.m = nil end
  names[1] = field2(h)
end
print(names[1] > 3)
