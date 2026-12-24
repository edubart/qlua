-- A hook set at the k-th of all the places where the program below can run
-- other code (callees, inlined or not, metamethods, iterators, __close,
-- callbacks of C functions, coroutines), for every k and many masks and
-- counts, in functions that are compiled by then: each event is compared
-- (event, line, function, level) until the hook removes itself.
collectgarbage("stop")   -- a collection clears dead stack slots: they are compared
local getinfo, sethook, getlocal = debug.getinfo, debug.sethook, debug.getlocal
local at, hits, mask, count, left = 0, 0, "", 0, 0
local H = 0
local function add(s) for i = 1, #s do H = (H * 31 + s:byte(i)) & 0xffffffffffff end end
local function hook(ev, line)
  local i = getinfo(2, "Slnt")
  local s = ev .. (line or "-") .. ":" .. i.linedefined .. ":" .. i.currentline ..
    ":" .. tostring(i.name) .. ":" .. i.namewhat .. tostring(i.istailcall)
  local n, v = getlocal(2, 1)
  add(s .. tostring(n) .. (math.type(v) and v or type(v)))
  left = left - 1
  if left == 0 then sethook() end
end
local function P(x)
  hits = hits + 1
  if hits == at then sethook(hook, mask, count) end
  return x
end
local function leaf(a, b) return a + b end
local function leafp(a) if a == 3 then P(a) end return a end
local function tail(a) return P(a) end
local function vara(...) local a, b = ...; P(a); return b, a, select("#", ...) end
local mt = {__add = function(a, b) return P(2) end, __lt = function() return P(true) end,
  __index = function(t, k) return P(4) end, __newindex = function(t, k, v) P(v) end,
  __concat = function(a, b) return P("c") end, __len = function() return P(3) end,
  __eq = function() return P(true) end, __call = function(self, x) return P(x) end,
  __unm = function() P(1) return 5 end, __close = function() P(0) end,
  __le = function() return P(false) end}
local O, O2 = setmetatable({}, mt), setmetatable({}, mt)
local function iter(t, i) P(0); i = i + 1; if i <= 3 then return i, t[i] end end
local T = {4, 2.5, 6}
local function nested(n)
  local s, x = 0, 0.5
  for i = 1, n do
    s = s + leaf(i, i) + leafp(i)
    for j = 1, 3 do
      x = x * 0.5 + j
      if j == 2 then s = s + P(1) end
    end
    if i & 1 == 0 then s = s + tail(i) else s = s - 1 end
  end
  return s, x
end
local function meta(n)
  local s = 0
  for i = 1, n do
    s = s + (O + i) + O.x + #O - (-O) + O(i)
    O.y = i
    if O < O2 then s = s + 1 end
    if O <= O2 then s = s + 1 else s = s - 1 end
    if O == O2 then s = s + 1 end
    local c = O .. i .. "a"
    s = s
      + #c
  end
  return s
end
local function loops(n)
  local s, k = 0, 0
  for i, v in iter, T, 0, O do s = s + v end
  for i, v in ipairs(T) do s = s + P(v) end
  while k < n do k = k + 1; if k == 3 then goto next end; s = s + P(k); ::next:: end
  repeat local up = k; k = k - 1; local f = function() up = up + 1; return P(up) end; s = s + f() until k <= 0
  do local c <close> = O; s = s + 1 end
  for i = 1, 3 do local c <close> = O2; if i == 2 then break end end
  local a, b, m = vara(s, k, 3)
  return a, b, m
end
local function cfun(n)
  local s = 0
  local t = {3, 1, 2}
  table.sort(t, function(a, b) P(a); return a < b end)
  local r = ("abc"):gsub("%w", function(c) return P(c) .. c end)
  local ok, e = pcall(function() P(1); error("x") end)
  local ok2, e2 = xpcall(function() local x = nil; return x.y end, function(m) P(m); return m end)
  local co = coroutine.wrap(function(a) for i = 1, 2 do P(i); a = a + coroutine.yield(i) end return a end)
  s = co(1) + co(2) + co(3)
  P(s)
  for w in ("a b"):gmatch("%w") do P(w); s = s + 1 end
  return #r + s + t[1]
end
local FS = {nested, meta, loops, cfun}
for i = 1, 80 do for _, f in ipairs(FS) do f(5) end end
for fi, f in ipairs(FS) do
  hits, at = 0, -1; f(4); local total = hits
  for k = 1, total do
    for c = 0, 23 do
      hits, at, left = 0, k, k % 3 == 0 and 9 or 60
      if c == 0 then mask, count = "l", 0 elseif c == 21 then mask, count = "cr", 0
      elseif c == 22 then mask, count = "crl", 3 elseif c == 23 then mask, count = "r", 0
      else mask, count = c % 5 == 0 and "l" or "", c end
      local a, b = f(4)
      sethook()
      add(tostring(a) .. tostring(b)); at = -1; f(3)
    end
    print(fi, k, H)
  end
end
