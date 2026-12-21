-- loops closed by a backward conditional jump (repeat-until, if+goto) in
-- functions entered once, under every mode (the back-edge counting of
-- such jumps was tried in round R1 and dropped by the breadth rule; the
-- case stays as a differential test); every value is printed
local function rep (n)
  local i, s, f, t = 0, 0, 0.5, {}
  repeat
    i = i + 1
    s = s + i % 7
    f = f * 1.0000001 + i / 3
    if i % 1000 == 0 then t[#t + 1] = s end
  until i >= n
  return i, s, f, #t, t[1], t[#t]
end
print("repeat", rep(30000))

local function gotoloop (n)
  local i, acc = 0, {}
  ::top::
  i = i + 1
  acc[i % 13 + 1] = (acc[i % 13 + 1] or 0) + i
  if i < n then goto top end
  return i, table.concat(acc, ",")
end
print("goto", gotoloop(25000))

-- test/testset and every compare kind closing the loop
local function kinds (n)
  local out = {}
  local i = 0
  repeat i = i + 1 until i == n                 -- EQ? (EQI)
  out[#out + 1] = i
  local x = 0.0
  repeat x = x + 0.5 until x >= n               -- GEI on a float
  out[#out + 1] = x
  local a, b = 0, n
  repeat a = a + 1 until not (a < b)            -- LT
  out[#out + 1] = a
  local s = "a"; i = 50
  repeat s = s .. "b"; i = i - 1 until #s > 40 and i < 0 -- TEST
  out[#out + 1] = s .. i
  local t, k = {}, nil
  repeat t[#t + 1] = #t; k = t[2000] until k    -- TEST on a table value
  out[#out + 1] = k
  local v = nil
  repeat v = (v or 0) + 1; local w = v > 3000 and v until w  -- TESTSET
  out[#out + 1] = v
  return table.concat(out, " ")
end
print("kinds", kinds(20000))

-- yields inside a repeat loop of a coroutine body entered once
local co = coroutine.wrap(function (n)
  local i, s = 0, 0
  repeat
    i = i + 1; s = s + i
    if i % 5000 == 0 then coroutine.yield(i, s) end
  until i >= n
  return "done", i, s
end)
for _ = 1, 5 do print("co", co(20000)) end

-- a count hook installed in the middle of a long repeat loop
local function hooked (n)
  local i, cnt = 0, 0
  repeat
    i = i + 1
    if i == n // 2 then
      debug.sethook(function () cnt = cnt + 1 end, "", 1000)
    end
  until i >= n
  debug.sethook()
  return i, cnt > 0
end
print("hook", hooked(40000))

-- errors raised inside a compiled repeat loop
local function err (n)
  local i = 0
  repeat
    i = i + 1
    if i == n then local z = nil; return z.x end
  until false
end
print("err", pcall(err, 20000))

-- (revived in round R7: the back-edge counting is in, switch
-- -DJIT_ABL_NOCONDBACK)
-- locals of the body used in the condition, captured by closures: the
-- loop closes them on every repetition (CLOSE before the back jump)
local function upv (n, cap)
  local fs, i = {}, 0
  repeat
    i = i + 1
    local x = i * 2
    local y <const> = x + 1
    if cap and i % 1000 == 0 then fs[#fs + 1] = function () x = x + 1; return x + y end end
  until x >= n and y > n
  local s = 0
  for _, f in ipairs(fs) do s = s + f() + f() end
  return i, #fs, s, fs[1] and fs[1](), fs[#fs] and fs[#fs]()
end
print("upv", upv(30000, true))
print("upv0", upv(30000, false))

-- nested repeat loops, break out of the inner one, goto out of both
local function nested (n)
  local i, s, o = 0, 0, {}
  repeat
    i = i + 1
    local j = 0
    repeat
      j = j + 1
      s = s + i * j
      if j == i % 7 then break end
    until j >= 5
    if s > n then goto done end
  until i >= 100000
  ::done::
  o[#o + 1] = i; o[#o + 1] = s
  local w, k = 0, 0
  while true do           -- a while loop left by a conditional jump
    k = k + 1
    if k > 20000 then break end
    w = w + k % 3
  end
  o[#o + 1] = w
  return table.concat(o, " ")
end
print("nested", nested(10 ^ 8))

-- count and line hooks around repeat loops: the events must be stock's
local function counted (n)
  local evs, lines = 0, 0
  debug.sethook(function (ev, l)
    evs = evs + 1
    if l then lines = lines + l end
  end, "l", 7)
  local i = 0
  repeat i = i + 1 until i >= n
  debug.sethook()
  return i, evs, lines
end
print("counted", counted(3000))
local function selfremove (n)
  local i, cnt, at = 0, 0, {}
  repeat
    i = i + 1
    if i == 1000 then
      debug.sethook(function ()
        cnt = cnt + 1
        at[#at + 1] = i
        if cnt == 30 then debug.sethook() end
      end, "", 3)
    end
  until i >= n
  return i, cnt, table.concat(at, ",")
end
print("selfremove", selfremove(40000))

-- the main chunk is entered once: a repeat loop in it, with an error
-- raised at the end and caught
local mi, ms = 0, 0
repeat
  mi = mi + 1
  ms = (ms + mi * 7) % 1000003
until mi >= 50000 and ms % 2 == 0
print("main", mi, ms)
print("mainerr", pcall(load([[
  local i = 0
  repeat i = i + 1; local t = i < 40000 and {} or nil; t.x = i until false]])))
