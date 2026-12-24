-- 'pcall' called from compiled code has a way without the C API
-- (ljit_r_call.c): results, errors, hooks, coroutines, variables to be closed
-- mutate: t1.pcall.ny t1.pcall.arg

local out = {}
local function put (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  out[#out + 1] = table.concat(t, " ")
end

local function many (n, ...) return ... end
local function err (e) error(e, 0) end
local callable = setmetatable({}, {__call = function (self, a) return a, "c" end})

local function all (n)
  for i = 1, n do
    put(pcall(many, i))
    put(pcall(many, i, nil))
    put(pcall(many, i, 1, nil, 3, i))
    put(pcall(select, 2, i, 7, 8))
    put(pcall(err, "e" .. i))
    put(pcall(err, nil))
    put(pcall(err, i))
    put(pcall(error))
    put(pcall(callable, i))
    put(pcall(nil, i))
    put(pcall(i))
    put(pcall(pcall))
    put(pcall(function () many(many(1, 2)); return (pcall()) end))  -- ('many': a free frame)
    put(pcall(pcall, err, i))
    local ok, a, b = pcall(many, 1, i)
    put(ok, a, b)
    local ok2 = pcall(err, i)
    put(ok2)
    pcall(many, 1, i)
    put((pcall(string.rep)))
  end
end
all(20)

-- variables to be closed, also with errors in them
local function closed (i, fail)
  local x <close> = setmetatable({}, {__close = function (_, e)
    put("close", i, e)
    if fail == 2 then error("second " .. i, 0) end
  end})
  if fail then error("first " .. i, 0) end
  return i
end
local function closes (n)
  for i = 1, n do
    put(pcall(closed, i))
    put(pcall(closed, i, 1))
    put(pcall(closed, i, 2))
  end
end
closes(20)

-- coroutines: 'pcall' can be left by a yield, inside of 'pcall' too
local function yielder (i)
  local v = coroutine.yield(i)
  if v % 3 == 0 then error("y" .. v, 0) end
  return v, i
end
local co = coroutine.wrap(function (n)
  for i = 1, n do
    put(pcall(yielder, i))
    put(pcall(pcall, yielder, i))
    put(pcall(closed, i, 2))
  end
  return "end"
end)
local v = co(20)
for i = 1, 100 do
  if v == "end" then break end
  v = co(i)
end
put(v)
-- (not across 'pcall' of the main thread)
local function noyield (n)
  for i = 1, n do put(pcall(coroutine.yield, i)) end
end
noyield(10)

-- too deep, and a stack that has to grow
local function deep (i) return deep(i + 1) + 1 end
local function grow (i) if i == 0 then return 0 end return 1 + grow(i - 1) end
local function stacks (n)
  for i = 1, n do
    local ok, m = pcall(deep, 1)
    put(ok, (tostring(m):match("stack overflow")))
    put(pcall(grow, 150 * i))
    put(select("#", pcall(table.unpack, {}, 1, 200)))
  end
end
stacks(8)
local function nest (i) if i == 0 then return "in" end return pcall(nest, i - 1) end
for i = 1, 30 do put(nest(i)) end
do  -- the limit of nested C calls
  local d = 0
  local function rec () d = d + 1; local ok, m = pcall(rec); return ok and m or m end
  for _ = 1, 5 do d = 0; rec(); put("depth", d) end
end

-- the frame that debug functions see
local function look ()
  local t = {}
  for l = 1, 3 do
    local i = debug.getinfo(l, "nSl")
    t[#t + 1] = i.what .. ":" .. tostring(i.name) .. ":" .. i.currentline
  end
  local n, v = debug.getlocal(2, 1)
  t[#t + 1] = tostring(n) .. "=" .. tostring(v)
  t[#t + 1] = tostring(debug.getlocal(2, 2))
  return table.concat(t, ",")
end
for i = 1, 20 do put(pcall(look)); put(pcall(look, i, i)) end
for i = 1, 5 do put((debug.traceback("m"):gsub("%[C%].*", ""))) end

-- hooks set and taken away inside, and what the hook of a return sees
local function sees (i)
  local seen = {}
  pcall(function (e)
    debug.sethook(function (ev)
      local t = debug.getinfo(2, "nSr")
      seen[#seen + 1] = ev .. t.what .. t.ftransfer .. "/" .. t.ntransfer .. (debug.getlocal(2, t.ftransfer) or "")
    end, "r")
    if e then error("x") end
  end, i % 2 == 0)
  debug.sethook()
  put(table.unpack(seen))
end
for i = 1, 20 do sees(i) end
local function hooked (i)
  local n = 0
  if i % 4 == 0 then debug.sethook(function (e) n = n + 1 end, "cr") end
  local ok, m = pcall(many, i, i)
  if i % 8 == 0 then pcall(err, "h") end
  debug.sethook()
  put(ok, m, n)
end
for i = 1, 40 do hooked(i) end
local function inside (i)
  debug.sethook(function () debug.sethook(); error("hook " .. i, 0) end, "c")
  math.abs(1)
end
for i = 1, 20 do
  put(pcall(inside, i))
end

print(table.concat(out, "\n"))
