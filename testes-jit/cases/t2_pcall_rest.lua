-- a region is left inside of an inlined pcall, after a store there (before one,
-- it is left at the pcall itself): the rest runs in C, then the loop goes on
-- mutate: t2.pcall.tail t2.pcall.count t2.pcall.mm t2.pcall.poll
local function objects (n)
  local t = {}
  for i = 1, n do t[i] = {v = i} end
  return t
end

-- calls f over objects; then the field v of one is of another type, first with an
-- operator that calls 'act'.  (xpcall: f is not inlined, or pcall would be too deep)
local function run (name, f, act)
  local t, q, out = objects(60), {v = 0}, {}
  for r = 1, 4 do xpcall(f, print, t, q) end
  local op = setmetatable({}, {__mul = function (a, b) act(); return b end})
  for _, v in ipairs {op, 1.5, "7", {}, 300, op} do
    t[40].v = v
    out[#out + 1] = tostring(select(2, xpcall(f, print, t, q)))
  end
  print(name, table.concat(out, " "))
end

-- how many C calls are left
local function depth (n)
  local d = n
  pcall(string.gsub, "a", "a", function () d = depth(n + 1) end)
  return d
end

-- (o may be q: v is read after the store)
local function get (o, q) q.v = 1; local v = o.v; return v * 2 + 1 end

local seen
local function count () seen = depth(1) end
local function loop1 (t, q)
  local s = 0
  for i = 1, #t do
    local ok, r = pcall(get, t[i], q)
    s = s + (ok and r or 1000)
  end
  return s
end
run("plain", loop1, count); print(seen)
print(coroutine.wrap(function () run("in a coroutine", loop1, count); return seen end)())

-- after a tail call
local function first (o, q) return get(o, q) end
local function loop2 (t, q)
  local s = 0
  for i = 1, #t do
    local ok, r = pcall(first, t[i], q)
    s = s + (ok and r or 1000)
  end
  return s
end
run("tail call", loop2, function () seen = debug.traceback("tail") end); print(seen)

-- in a metamethod: C calls count as before after it, also after many
local mt = {__index = function (o, k) local q = o.q; q.v = 1; local v = o.v; return v * 2 end}
local function field (o) return o.w + 1 end
local function loop3 (t)
  local s = 0
  for i = 1, #t do
    local ok, r = pcall(field, t[i])
    s = s + (ok and r or 1000)
  end
  return s
end
local function metamethod (n)
  local t, q, s = objects(60), {v = 0}, 0
  for i = 1, #t do t[i].q = q; setmetatable(t[i], mt) end
  for r = 1, 4 do loop3(t) end
  for r = 1, n do
    t[r % 60 + 1].v = r % 3 == 0 and r + 0.5 or r % 3 == 1 and "7" or r
    s = s + loop3(t)
  end
  return s
end
print("metamethod", depth(1), metamethod(150), depth(1))

-- the results of a call are arguments of another, which refuses one (300)
local function one (o, q) local v = o.v; q.v = 1; return v end
local function open (o, q) local s = string.char(one(o, q)); return #s end
local function loop4 (t, q)
  local s = 0
  for i = 1, #t do
    local ok, r = pcall(open, t[i], q)
    s = s + (ok and r or 1000)
  end
  return s
end
run("open", loop4, count)

-- a hook is set there
local lines
local function hook () lines = lines + 1 end
local function loop5 (t, q)
  local s = 0
  for i = 1, #t do
    local ok, r = pcall(get, t[i], q)
    s = s + (ok and r or 1000)
    if ok then s = s + 1 end
  end
  debug.sethook()
  return s
end
run("hook", loop5, function () lines = 0; debug.sethook(hook, "l") end); print(lines)
