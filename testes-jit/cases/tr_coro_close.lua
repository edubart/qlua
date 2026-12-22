-- regions: yields in the middle of loops with inlined calls, many
-- coroutines in the same region, to-be-closed variables (order, errors),
-- closures over the region's slots called in the loop and after it, and
-- the stack moved by deep calls.
local function P(...) local t = table.pack(...) for i = 1, t.n do local v = t[i] t[i] = type(v)=="table" and "T" or tostring(v) end print(table.concat(t, " ")) end
local yield = coroutine.yield
local function leaf(a, b) return a * 2 + b end
local function gen(n, y0)
  local s, t = 0, 1.5
  for i = 1, n do
    s = s + leaf(i, 3); t = t * 0.5 + i; s = s ~ 7
    if i % 4 == 0 then local r = yield(s, t); s = s + r; t = t + r end
    s = s + leaf(s & 15, i); t = t - 0.25
    for j = 1, 3 do s = s + j; t = t + 0.5; if s % 11 == 0 then s = s + yield(j) end end
  end
  return s, t
end
local function drive(n) local co = coroutine.create(gen) local r = {coroutine.resume(co, n)} local acc = {}
  while coroutine.status(co) ~= "dead" do acc[#acc + 1] = tostring(r[2]) .. ":" .. tostring(r[3]) r = {coroutine.resume(co, #acc % 3 + (#acc % 5 == 0 and 4 or 0))} end
  return #acc, acc[#acc], acc[#acc // 2], table.unpack(r) end
for i = 1, 30 do P(drive(10 + i)) end
-- many live at once, interleaved
local cs = {} for i = 1, 40 do cs[i] = coroutine.wrap(function() local s = 0 for k = 1, 60 do s = s + leaf(k, i); s = s * 3; s = s ~ k; if k % 3 == i % 3 then yield(s) end s = s - i end return "end", s end) end
for r = 1, 20 do local h = 0 for i = 1, 40 do h = h * 31 + cs[i]() end P(h) end
-- close: order, errors, values seen
local order = {}
local function clo(tag, err) return setmetatable({}, {__close = function(_, e) order[#order+1] = tag .. ":" .. tostring(e) if err then error(err, 0) end end}) end
local function tb(n, brk, bad)
  local s, t = 0, 0.5
  for i = 1, n do
    local c <close> = i % 7 == 0 and clo("c" .. i) or nil
    s = s + i * 2; t = t + 0.5; s = s ~ 3
    if i == brk then break end
    local d <close> = i % 9 == 0 and clo("d" .. i, bad and "bad" .. i) or false
    s = s + leaf(s & 7, i); t = t * 0.5
    if s % 101 == 0 then goto next end
    s = s + 1
    ::next::
  end
  return s, t
end
for i = 1, 40 do order = {} P(pcall(tb, 30, 0)) end P(table.concat(order, " "))
order = {} P(pcall(tb, 50, 27)) P(table.concat(order, " ")) order = {} P(pcall(tb, 50, 0, true)) P(table.concat(order, " "))
-- closures over region slots, called while the loop runs and after
local function up(n, call)
  local a, b, c, fs = 1, 2.5, 3, {}
  local function inc() a = a + 1 b = b * 0.5 return a end
  for i = 1, n do
    c = c + a; c = c * 2; c = c ~ i; b = b + i
    if i % 5 == 0 then inc() end
    local k = c & 7
    if i % 8 == 0 then fs[#fs + 1] = function(x) k = k + x; return k + i end; k = k + 1; c = c + fs[#fs](2); c = c + k end
    a = a + k; a = a & 0xffff
    if call and i == 50 then call(inc) end
  end
  local r = 0 for _, f in ipairs(fs) do r = r + f(1) end
  return a, b, c, r
end
for i = 1, 30 do up(40) end P(up(100)) P(up(100, function(inc) for i = 1, 5 do inc() end end)) P(pcall(up, 100, function(inc) debug.setupvalue(inc, 1, 2.5) end)) P(pcall(up, 100, function(inc) debug.setupvalue(inc, 2, "7") end))
-- stack reallocation below the region (deep recursion at a call), and shrinking by GC
local function deep(d) if d == 0 then return 1 end return 1 + deep(d - 1) end
local function mv(n, d) local s, t = 0, 0.5 local function g() return s end for i = 1, n do s = s + i * 3; t = t * 0.5 + 1; s = s ~ 5; if i % 16 == 0 then s = s + deep(d * i); t = t + 1 collectgarbage() end s = s + g() % 7; s = s + leaf(i, s & 3) end return s, t end
for i = 1, 20 do mv(40, 1) end for d = 1, 60, 7 do P(coroutine.wrap(mv)(100, d)) end
