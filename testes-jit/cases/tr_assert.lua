-- 'assert' of a comparison whose results nobody wants: where the condition
-- holds, a region goes on after the call, and makes no message.
local T = {}
function T.range (t, i, n)
  assert(i >= 1 and i <= n, "out of range")
  return t[i]
end
function T.nomsg (t, i, n) assert(i <= n); return t[i] end
function T.eq (t, i, n) assert(i ~= n + 1, "equal"); return t[i] end
function T.isnil (t, i, n) assert(t[i] ~= nil, "nil"); return t[i] end
function T.type (t, i, n) assert(type(t[i]) == "number", "no number"); return t[i] end
function T.notnot (t, i, n) assert(not (i > n), "not"); return t[i] end
function T.either (t, i, n) assert(i < 5 or i <= n, "either"); return t[i] end
function T.number (t, i, n) assert(i <= n, 12.5); return t[i] end
function T.object (t, i, n) assert(i <= n, t); return t[i] end   -- (not joined)
function T.many (t, i, n) assert(i <= n, "a", "b", 3); return t[i] end
function T.made (t, i, n) assert(i <= n, "at " .. i); return t[i] end
function T.wanted (t, i, n) local ok, m = assert(i <= n, "w"); return ok and m == "w" and t[i] or 0 end
function T.tail (t, i, n) return assert(i <= n, "tail") and t[i] end
function T.const (t, i, n) assert(true, "const"); return t[i] end
function T.two (t, i, n)
  assert(i <= n, "first"); assert(t[i] ~= 77, "second")
  return t[i]
end
function T.locals (t, i, n)   -- (the slots of the call are locals after it)
  local a = i * 2
  assert(i <= n, "locals")
  local b, c, d
  local e = a + 1
  return e, b, c, d
end
function T.inloop (t, i, n)
  local s = 0
  for k = 1, 3 do assert(k + i <= n + 3, "inner"); s = s + k end
  return s
end

local function loop (f, t, n, m)
  local s = 0
  for i = 1, m do
    local a, b, c, d = f(t, i, n)
    s = (s + a) % 100003
    if b or c or d then s = -1 end
  end
  return s
end
local function err (e) return type(e) == "table" and "table" or (tostring(e):gsub("^.-:%d+: ", "")) end
local names = {}
for k in pairs(T) do names[#names + 1] = k end
table.sort(names)
local t, u = {}, {}
for i = 1, 300 do t[i] = i * 3 % 1000; u[i] = i + 0.5 end
t[250] = 77
for _, k in ipairs(names) do
  local f = T[k]
  io.write(k)
  for _, v in ipairs{t, u} do
    for r = 1, 4 do io.write(" ", loop(f, v, 200, 200)) end
    for _, m in ipairs{201, 300, 301} do
      local ok, e = pcall(loop, f, v, 200, m); io.write(" ", tostring(ok), " ", err(e))
      ok, e = pcall(loop, f, v, 400, m); io.write(" ", tostring(ok), " ", err(e))
    end
    io.write(" ", loop(f, v, 200, 200))
  end
  print()
end

-- another function in the global, in the middle of the loop
do
  local old, count = assert, 0
  local function body (n, at)
    local s = 0
    for i = 1, n do
      if i == at then assert = function (c, m) count = count + 1; return c, m end end
      assert(i > 0, "positive")
      s = s + i
    end
    return s
  end
  for r = 1, 5 do body(200, 0) end
  print(body(200, 150), count); assert = old
  print(body(200, 0), count)
  assert = function (c, m) count = count + 1 end
  print(body(200, 0), count); assert = old
  print(body(200, 0), count)
end

-- a hook and debug.getlocal beside it, and an error with a traceback
do
  local function body (n, x)
    local s = 0
    for i = 1, n do
      assert(i <= x, "limit")
      s = s + select(2, debug.getlocal(1, 1))
    end
    return s
  end
  print(body(100, 100), pcall(body, 100, 60))
  local calls = 0
  debug.sethook(function () calls = calls + 1 end, "c")
  body(50, 100); debug.sethook()
  print(calls)
end

-- deep recursion: the call that is left out would need room
do
  local function deep (n, m) assert(n >= 0, "deep"); if n == 0 then return m end return 1 + deep(n - 1, m) end
  for r = 1, 50 do deep(100, r) end
  print(deep(5000, 1), (pcall(deep, 1e7, 1)))
end

-- it does nothing at all: the next instruction ends the loop, or is a jump
do
  local function last (t)
    local n = 0
    for k, v in pairs(t) do n = n + k; assert(type(v) == "boolean") end
    for _, v in ipairs(t) do n = n + 1; assert(type(v) == "boolean", "x") end
    for i = 1, #t do n = n + 1; assert(t[i] ~= nil) end
    local i = 0
    while i < #t do i = i + 1; assert(i > 0) end
    repeat i = i - 1; assert(i >= 0) until i == 0
    return n
  end
  local t = {}
  for i = 1, 100 do t[i] = i % 3 == 0 end
  for r = 1, 20 do last(t) end
  print(last(t)); t[50] = 1
  print((pcall(last, t)))
end
