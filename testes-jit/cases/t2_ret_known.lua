-- Tier 2: an inlined function gives true, false or nil to a condition, which then
-- goes on without a test ('knowntest'): with the value still wanted, two tests in
-- a row, several ways to return, tail calls, one inside another, loops that end
-- with the call, and hooks and errors behind it.

collectgarbage("stop")  -- (when the collector runs changes how much is compiled)
local N = 3000

local function near (a, b, r) local d = a - b return d * d < r end
local function flag (x)
  if x % 3 == 0 then return true end
  if x % 7 == 0 then return false end
  if x % 5 == 0 then return x end
end
local function nay (x) return not near(x, 4, 5) end
local function tail (x) return near(x, 4, 5) end
local function both (x) return x > 2 and tail(x) end
local function two (x) return x > 4, x end
local P = {}; P.__index = P
function P:has (x) return self.lo <= x and x < self.hi end
function P:any (x) for _, o in ipairs(self) do if o:has(x) then return true end end return false end
local function new (lo, hi) return setmetatable({ lo = lo, hi = hi }, P) end
local set = new(0, 0); set[1] = new(1, 3); set[2] = new(6, 8)

local function conds (n)
  local a, b, c, d, e = 0, 0, 0, 0, 0
  for i = 1, n do
    local x = i % 11
    if near(x, 5, 9) then a = a + 1 end
    if not near(x, 5, 9) then b = b + x end
    if flag(x) then c = c + x else c = c - 1 end
    if nay(x) then d = d + x end
    if tail(x) and not both(x) or flag(x + 1) then e = e + x end
    if two(x) then e = e + 100 end
    if set[1]:has(x) or set:any(x) then a = a + 1000 end
  end
  return a, b, c, d, e
end
print("conditions", conds(N))

-- the value is wanted after the test
local function values (n)
  local count, s = { [true] = 0, [false] = 0 }, 0
  for i = 1, n do
    local x = i % 11
    local q = near(x, 5, 9) and flag(x) or nil
    local r = near(x, 5, 9) or x
    local t = flag(x) and "yes" or flag(x + 1)
    if q then s = s + 1 elseif q == false then s = s + 100 end
    count[near(x, 2, 2)] = count[near(x, 2, 2)] + 1
    if r == true then s = s + 10000 else s = s + r end
    if t == nil then s = s + 1000000 elseif t == "yes" then s = s + 3 elseif not t then s = s + 5 end
  end
  return s, count[true], count[false]
end
print("values", values(N))

-- loops
local function loops (n)
  local s = 0
  for i = 1, n do
    local x = i % 11
    while near(x, 5, 9) do s = s + x; x = x + 1 end
    repeat x = x + 1; s = s + 1 until near(x, 20, 2)
    repeat x = x - 1 until not near(x, 18, 9)
    s = s + x
    if flag(x) then goto continue end
    s = s + 7
    ::continue::
  end
  return s
end
print("loops", loops(N))

-- the operands become others: an error behind the condition, and a hook
local function late (n, t)
  local s = 0
  for i = 1, n do
    if near(t[i % #t + 1], 5, 9) then s = s + 1 else s = s + t[1] end
  end
  return s
end
for i = 1, 5 do late(N, { 1, 5, 9 }) end
print("floats", late(N, { 1.5, 5, 9.25 }))
print("error", pcall(late, N, { 1, 5, {} }))
print("again", late(N, { 1, 5, 9 }))
do
  local lines, seen = 0, {}
  debug.sethook(function (_, l) lines = lines + 1; seen[l] = true end, "l")
  print("hook", conds(20))
  debug.sethook()
  local k = 0; for _ in pairs(seen) do k = k + 1 end
  print(lines, k)
end
print("conditions", conds(N))
-- decide: entries 7944; deopts 11;
