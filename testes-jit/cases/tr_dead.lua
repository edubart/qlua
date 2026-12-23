-- tier 2: registers of dead slots are not stored ('liveness' in ljit_r_tr.c, points
-- t2.dead.*).  Each part has another reader of a slot after the region gave its
-- register up: the debug library, a closure, the code after an exit, the callers of
-- an inlined function, a call with open operands, SETLIST, CONCAT, <close>.
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  print(table.concat(t, " "))
end
local names = {}
local function slots (level)      -- the named variables of a function
  local t = {}
  for i = 1, 100 do
    local n, v = debug.getlocal(level + 1, i)
    if n == nil then break end
    if type(v) == "table" or type(v) == "function" then v = type(v) end
    if n ~= "(temporary)" then t[#t + 1] = n .. "=" .. tostring(v) end
  end
  names[#names + 1] = table.concat(t, " ")
end
local spy = setmetatable({}, {__index = function () slots(2); return 1 end})
local function flush () for i = 1, #names do print(i, names[i]) end names = {} end

-- variables read before but not after, those of one 'local' with a condition
local function unread (n, t, c)
  local s = 0
  for i = 1, n do
    local a, b = i * 2.5, i + 7
    local p, q = i * 3, (c and i) or n
    a = a + 1
    s = s + a * a - b * b
    if i % 20 == 0 then s = s + spy[i] end
    p = q + i
    s = s + t[i % 4 + 1]
  end
  return s
end
show(unread(60, {1, 2, 3, 4}, true)); flush()
show(unread(60, {1, 2.5, 3, 4}, false)); flush()

-- parameters that change and variables that a closure captures, also in a function
-- that is inlined
local function part (x, y, t) x = x * 2; y = y - x; return t[y] + x end
local function shown (n, k, t)
  local kept, s = 0, 0
  local function get () return kept end
  for i = 1, n do
    k = k + i; kept = k * 2
    s = s + k * kept + part(i, k, t)
    if i % 20 == 0 then s = s + spy[i] + get() end
    kept = s; k = kept % 7
  end
  return s, k, get()
end
local any = setmetatable({}, {__index = function (_, y)
  if y % 5 == 0 then slots(2); slots(3) end
  return 1
end})
for _ = 1, 2 do show(shown(60, 1, any)); flush() end

-- variables of a function that raises an error, seen by the handler
local function raise (n, bad)
  local s = 0.0
  for i = 1, n do
    local last, half = i * 2, i / 2
    local x = i == bad and "x" or i
    s = s + last * half + last * 2
    s = s + x * 1.5
    half = s
  end
  return s
end
local function handler (m) slots(2); return m end
for _, bad in ipairs{0, 50, 7} do show(xpcall(raise, handler, 60, bad)) end
flush()

-- closures: the slot is read when it is closed (stripped code has no names that
-- would keep it alive)
local function closures (n)
  local fs, s = {}, 0
  for i = 1, n do
    do
      local v = i
      fs[i] = function (d) v = v + d; return v end
      v = v * 2 + i; v = v - 1
      s = s + v * v
    end
    local w <close> = setmetatable({}, {__close = function () fs[0] = i end})
  end
  local r = {}
  for i = 1, n do r[i] = fs[i](1) end
  return s, fs[0], table.concat(r, " ")
end
local stripped = load(string.dump(closures, true))
for _ = 1, 3 do
  show(closures(60)); show(closures(3)); show(stripped(60)); show(stripped(3))
end

-- values that only the next turn of a loop reads, without names
local function turns (t, n)
  local i, s, p, q = 1, 0, 1, 2.5
  while i <= n do
    local x = t[i]
    s = s + x * p; p, q = p + i, q * 0.5 + p
    repeat p = p - 7; i = i + 1 until p < 50
  end
  return s, p, q, i
end
turns = load(string.dump(turns, true))
do
  local t = {}
  for i = 1, 90 do t[i] = i % 23 == 0 and i + 0.5 or i % 31 == 0 and tostring(i) or i end
  for _ = 1, 4 do show(turns(t, 90)) end
end

-- a value that is read on one way only: 'p = v or p' (TESTSET writes when it
-- jumps), and before a new value on the other
local function ways (t, n)
  local s, p, q = 0, 1, 2
  for i = 1, n do
    p = i * 3 + s % 7; q = i * 5 + s % 11
    s = (s + p * p - q * p) % 1000003
    if i % 4 == 0 then s = s + 1 end
    local v = t[i]
    p = v or p
    s = (s + p * 2 + p * p) % 1000003
    if s % 3 == 0 then s = s + q * 2 end
    q = i
    s = s + q * p
  end
  return s
end
ways = load(string.dump(ways, true))
for _ = 1, 3 do
  local t = {}
  for i = 1, 90 do t[i] = i % 3 == 0 and i end
  show(ways(t, 90)); t[50] = 50.5; show(ways(t, 90))
end

-- an exit in an inlined function: temporaries of the callers
local function inner (x, y) local z = x - y; return z * x end
local function outer (x, y) return (x + y) * 3 - inner(x, y) * (x - 1) end
local function callers (t, n)
  local s = 0
  for i = 1, n do
    s = s + (i * 7) - ((i + 3) * outer(t[i], i)) % 1001 + (i ~ 5)
  end
  return s
end
local t = {}
for i = 1, 80 do t[i] = i * 3 end
show(callers(t, 80))
t[60] = 60.5; show(callers(t, 80))
t[61] = "17"; show(callers(t, 80))
t[62] = setmetatable({}, {__add = function (_, b) slots(2); return b end,
  __sub = function (_, b) return 2 end, __mul = function () return 3 end})
show(pcall(callers, t, 80)); t[62] = 1; flush()

-- a value returned by an inlined function is a copy of a slot of its frame
local function pick (x, y) local r = x * 2; local q = r + y; return r, q end
local function one (x) local r = x * 2; return r end
local function copies (t, n)
  local a, b, s = 0, 0, 0
  for i = 1, n do
    a = one(t[i])
    if i % 3 == 0 then b = a elseif i % 3 == 1 then b = one(i) end
    s = s + b
    if i % 9 == 0 then a = one(b) end
    s = s + a - (one(a) & 15)
  end
  return a, b, s
end
for i = 60, 62 do t[i] = i end
show(copies(t, 80)); show(pick(1, 2)); t[70] = 70.0; show(copies(t, 80))

-- open operands: calls, returns, constructors, varargs
local function two (a, b) return a, b end
local function sum (...)
  local s = 0
  for i = 1, select("#", ...) do s = s * 3 + (select(i, ...)) end
  return s
end
local function open (n, ...)
  local s, u = 0, nil
  for i = 1, n do
    s = s + sum(i * 2, i + 1, two(i * 3, i - 1)) + sum(i * 5, ...)
    u = {i * 2, i + 3, two(i, i * 7)}
    local x, y = i * 3, i + 0.5
    s = s + sum(x, i, x + 1, two(i, x)) + x * i + y
    u = {i, x, y, x, two(x, i)}
    s = (s + #u + u[1] + u[2] - u[3] + u[4] + u[6]) // 1 | 0
    s = s + #u + u[1] + u[2] + u[4]
    s = s + #string.format("%d %d %s", i * 9, i - 5, string.rep("x", i % 7))
    s = (s ~ sum(i * 4, math.max(i, 3))) & 0xffffff
  end
  return s * 2, two(s + 1, s - 1)
end
for _ = 1, 3 do show(open(60, 4, 5.5 // 1 | 0, 6)) end
local function few (n)            -- (enough arithmetic for a region)
  local s = 0
  for i = 1, n do
    local x, y = i * 3, i + 0.5
    s = (s + x * x - i * x + (x * 5 + i) * (x - i) + (i * 7 - x) * i) % 1000003
    s = s + sum(x, i, x + 1, two(i, x)) + x * i + y
    s = s // 1 | 0
  end
  return s
end
for _ = 1, 3 do show(few(60)) end

-- concatenation, comparisons and conditions between temporaries
local function mixed (n, y)
  local o, s = {}, 0
  for i = 1, n do
    local z = (i * 2) + (i > 50 and y or i) * ((i % 2 == 0) and 3 or 4)
    if (z * 2) < (i + y) then s = s + 1 else s = s - z end
    if i % 10 == 0 then o[#o + 1] = (i * 3) .. ":" .. (i / 2) .. ":" .. (y and z) end
  end
  return s, table.concat(o, " ")
end
show(mixed(60, 5)); show(mixed(60, 5.5)); show(pcall(mixed, 60, "7"))

-- coroutines: the frame rests while others run; a hook sees it
local function gen (n)
  local s = 0
  for i = 1, n do
    local a, b = i * 2, i * 0.5
    s = s + (a * 3) + (coroutine.yield(b + i) or 1) - (b * 2)
    a = s
  end
  return s
end
local cs, r = {}, {}
for k = 1, 3 do cs[k] = coroutine.wrap(gen) end
for i = 1, 41 do
  for k = 1, 3 do r[k] = i == 1 and cs[k](40) or cs[k](i * k) end
end
show(r[1], r[2], r[3])
local hits = 0
local function hooked (n)
  local s = 0
  for i = 1, n do
    local a, b = i * 2, i + 0.5
    if i == 40 then
      debug.sethook(function () hits = hits + 1; if hits == 3 then slots(2) end end, "l")
    end
    a = i * 5; b = a - 0.5
    s = s + i
  end
  debug.sethook()
  return s
end
show(hooked(60), hits); flush()

-- the collector, with stale values of all kinds in the slots
local function garbage (n)
  local s = 0
  for i = 1, n do
    local q = {i}
    s = s + #(("k"):rep(i % 5) .. i) + (i * 3) * #q
    if i % 16 == 0 then collectgarbage() end
    s = s + (#q + i) * 2
  end
  return s
end
show(garbage(100)); collectgarbage(); show(garbage(100))
