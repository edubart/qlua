local MX = math.maxinteger
-- tier-2 regions: call-outs that yield, grow the stack, set hooks, run the
-- GC; types changing between resumes; inlined callees with aliasing
local function grow(n) if n == 0 then return 0 end return grow(n - 1) + 1 end
local Y = coroutine.yield
local mode = 0
local function out(x)       -- call-out from inside a region
  if mode == 1 then Y(x) end
  if mode == 2 then grow(3000) end
  if mode == 3 then collectgarbage() end
  if mode == 4 then debug.sethook(function() end, "", 7) end
  if mode == 5 then debug.sethook() end
  if mode == 6 then local t = setmetatable({}, {__gc = function() mode = 0 end}) t = nil collectgarbage() end
  return x
end
local function body(a, b, n)
  local s, f = 0, 0.5
  for i = 1, n do
    s = s + a * i
    f = f * 1.5 + b
    if i % 3 == 0 then s = s + out(i) end
    f = f - s
  end
  return s, f
end
for m = 0, 6 do
  mode = m
  for _, args in ipairs{{1, 2.5}, {3, 0.25}, {1.5, 2}, {2, 3}, {MX or 7, -1.0}} do
    local co = coroutine.wrap(function(a, b) return "done", body(a, b, 10) end)
    local r = {co(args[1], args[2])}
    local k = 0
    while r[1] ~= "done" and k < 20 do
      k = k + 1
      -- change types between resumes (makes the region deopt and recompile)
      if k == 2 then local c2 = coroutine.wrap(function() return body(1.25, 2, 12) end) r[#r + 1] = c2() end
      r = {co()}
    end
    debug.sethook()
    print(m, args[1], args[2], table.concat({tostring(r[1]), tostring(r[2]), tostring(r[3])}, " "))
  end
end
-- several coroutines suspended inside the same region at once, with
-- different types; resumed in reverse order
mode = 1
local cos = {}
for k, a in ipairs{1, 2.5, 3, 0.5, 7} do
  cos[k] = coroutine.wrap(function() return "done", body(a, k, 9) end)
  cos[k]()
end
for round = 1, 4 do
  for k = #cos, 1, -1 do io.write(tostring(cos[k] and select(2, pcall(cos[k])) or "-"), " ") end
  print()
end
mode = 0
-- inlined leaf callees: arguments aliased with the destination, many args
local function add(x, y) return x + y end
local function mix(x, y, z, w, v) return x * y - z + w * v end
local function sq(x) return x * x end
local function inl(a, b, n)
  local c, d, e = a, b, 0
  for i = 1, n do
    a = add(a, a)
    b = add(b, a) * 0.5
    c = mix(c, d, e, a, b)
    d = sq(d) % 1000
    e = mix(i, i, i, i, i) + add(e, i)
    a = a % 97
  end
  return a, b, c, d, e
end
for _, args in ipairs{{1, 2}, {1.5, 2}, {1, 2.5}, {3, 4}, {0.5, 0.25}, {1, 2}, {math.maxinteger, 3}} do
  for r = 1, 3 do print(pcall(inl, args[1], args[2], 8)) end
end
-- parameter types of an inlined callee changing between iterations
local function cg(n)
  local s = 0
  local v = 1
  for i = 1, n do
    s = s + sq(v)
    if i == 4 then v = 1.5 end
    if i == 7 then v = 2 end
    if i == 9 then v = "3" end
  end
  return s
end
for r = 1, 4 do print(pcall(cg, 12)) end
-- region entered at FORPREP with one type and at the back edge with another
local function fe(x, n)
  local s = x
  for i = 1, n do
    s = s * 2 + i
    if i == 3 then s = s + 0.5 end
  end
  return s
end
for r = 1, 4 do print(fe(1, 6), fe(1.5, 6), fe(1, 2), fe(2^62, 6)) end
