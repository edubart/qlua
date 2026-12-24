-- Tier 2: functions called with fewer arguments than parameters are inlined:
-- the other parameters are nil, also in frames made real in the middle of
-- the function, after a tail call, and where the slot had a value before.
local N = 300
local function opt (a, b, c)
  c = c or 5
  if b == nil then b = a end
  return a + b * c
end
local function tail (a, b, c) return opt(a) end
local function show (a, b, c)  -- leaves the region now and then
  if a % 97 == 0 then
    local out = {}
    for i = 1, 3 do out[i] = tostring((select(2, debug.getlocal(1, i)))) end
    print(table.concat(out, " "))
  end
  return b == nil and c == nil and a or -a
end
local function counts (a, b) if b then return b + 1 end return a end
local function run (n)
  local s, x = 0, 1
  for i = 1, n do
    s = s + opt(i) + opt(i, 2) + opt(i, 1, 1) + tail(i, 7, 8)
    s = s + (opt(opt(i), opt(3)))  -- (the slots had other arguments)
    s = s + show(i) + show(i, nil)
    s = s + counts(i) + counts(i, i * 0.5) + counts(i)
    s = s + (function (p, q) p = p + 1; q = q or p; return p * q end)(i)
  end
  return s
end
for k = 1, 4 do print(run(N)) end

-- none at all, methods, all missing ones captured or changed
local C = {}; C.__index = C
function C:get (k, d) local v = self[k]; if v == nil then return d end return v end
function C.none (a, b) return a == nil and b == nil end
local o = setmetatable({ 1, 2.5 }, C)
local function objs (n)
  local s, t = 0, 0
  for i = 1, n do
    s = s + (o:get(i % 3) or 10) + o:get(9, i)
    if C.none() and not C.none(i) then t = t + 1 end
    local f = function (a, b) b = (b or 0) + 1; a = a or b; return a + b end
    s = s + f() + f(i) + f(i, i)
  end
  return s, t
end
for k = 1, 4 do print(objs(N)) end

-- errors and yields with a missing argument
local function bad (a, b) if a == 250 then return a + b end return a end
local function errs (n) local s = 0; for i = 1, n do s = s + bad(i) end return s end
print(errs(249)); print(pcall(errs, 300))
local function wait (a, b) if a % 100 == 0 then coroutine.yield(a, b) end return b or a end
local co = coroutine.wrap(function () local s = 0; for i = 1, N do s = s + wait(i) end return "end", s end)
for _ = 1, 4 do print(co()) end
