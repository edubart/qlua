local out = {}
local function work(n)
  local s = 0
  for i = 1, n do
    s = s + i % 3
    if i == n // 2 then
      debug.sethook(function(ev, line) out[#out+1] = ev .. ":" .. tostring(line) end, "l")
    end
    if i == n // 2 + 2 then debug.sethook() end
  end
  return s
end
for rep = 1, 30 do out = {} local r = work(20) if rep == 1 or rep == 30 then print(r, table.concat(out, " ")) end end
-- count hook that installs a line hook, then removes everything
local cnt = 0
local function loop(n) local a = 0 for i = 1, n do a = a + i end return a end
for rep = 1, 30 do loop(50) end
cnt = 0; local lines = 0
debug.sethook(function(ev)
  if ev == "count" then cnt = cnt + 1
    if cnt == 3 then debug.sethook(function(e, l) lines = lines + 1 if lines > 10 then debug.sethook() end end, "l") end
  end
end, "", 7)
print(loop(1000), cnt, lines)
debug.sethook()
-- hook in coroutine only
local co = coroutine.create(function(n)
  local s = 0
  for i = 1, n do s = s + i if i % 10 == 0 then coroutine.yield(s) end end
  return s
end)
for rep = 1, 3 do loop(100) end
local c2 = 0
debug.sethook(co, function() c2 = c2 + 1 end, "", 1)
local res = {}
while true do local ok, v = coroutine.resume(co, 55) res[#res+1] = tostring(v) if coroutine.status(co) == "dead" then break end
  if #res == 2 then debug.sethook(co) end end
print(table.concat(res, ","), c2 > 0)
-- return hook / call hook with getinfo on compiled frames
local function lev3() return debug.traceback("tb", 1) end
local function lev2(x) local y = x + 1 return lev3(), y end
local function lev1(x) for i = 1, 3 do x = x + i end return lev2(x) end
for rep = 1, 50 do local tb, y = lev1(rep) if rep == 1 or rep == 50 then print(tb, y) end end
local calls = {}
debug.sethook(function(ev) local i = debug.getinfo(2, "nSl") calls[#calls+1] = ev .. ":" .. tostring(i.name) .. ":" .. i.currentline end, "cr")
lev1(1)
debug.sethook()
print(#calls, table.concat(calls, " ", 1, math.min(#calls, 12)))
