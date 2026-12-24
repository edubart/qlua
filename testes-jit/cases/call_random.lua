-- math.random without a C call (CALL__mrand0, 1, 2 in ljit_s_intr.c): the same
-- numbers from the same state as the library, also after an interval of one
-- value (t1.rand.one); an empty one (t1.rand.empty), arguments that are no
-- integers (t1.rand.int, .int1, .int2), hooks and another function
-- (t1.im.random.id) take the real call
local random, randomseed = math.random, math.randomseed
local function mix (h, v)
  if math.type(v) == "float" then v = math.floor(v * 2^53) end
  return (h * 31 + v) % 0x7fffffffffffff
end

for _, seed in ipairs{1, 42, -7, 123456789} do
  randomseed(seed)
  local h, f, lo, hi = 0, 0.0, 1, 0
  for i = 1, 500 do
    local x = random()
    h = mix(h, x); f = f + x; if x < lo then lo = x end if x > hi then hi = x end
    h = mix(h, random(10)); h = mix(h, random(1)); h = mix(h, random(i))
    h = mix(h, random(-3, 3)); h = mix(h, random(i, i)); h = mix(h, random(i, i + 1))
    h = mix(h, random(0, 0xffffffff)); h = mix(h, math.random(math.mininteger, math.maxinteger) >> 3)
    h = mix(h, random(math.maxinteger)); h = mix(h, random(math.mininteger, 0) >> 5)
    if i % 50 == 0 then h = mix(h, random(0) >> 1); h = mix(h, random(5.0)); h = mix(h, random("6"));
                        h = mix(h, random(2.0, 9)); h = mix(h, random(2, "9")) end
  end
  print(seed, h, f, lo, hi, random(1000))
end

-- errors use up a number, too
local function one (n) local r = random(n) return r end
local function two (a, b) local r = random(a, b) return r end
randomseed(3)
for i = 1, 100 do one(i) two(i, i + 5) end
for r = 1, 3 do  -- (after an error the fast way needs a correct call first)
  print(pcall(one, -r)); print(pcall(one, 1.5)); print(pcall(one, {})); print(pcall(one, nil))
  print(pcall(two, 5, 4)); print(pcall(two, 1, nil)); print(pcall(two, 1.5, 2)); pcall(two, 1, 2) print(pcall(two, -1.5, 2)); pcall(two, 1, 2) print(pcall(two, 1, 2.5))
  print(pcall(two, math.maxinteger, math.mininteger)); one(1) two(2, 2) print(one(1000), two(1, 6))
end

-- other functions under the name
local function call (random, a, b)
  local n = 0
  for i = 1, 60 do n = n + (random(a) or 0) + (random(a, b) or 0) + (random() or 0) end
  return n
end
randomseed(5)
print(call(random, 4, 9), call(function (a, b) return (a or 1) - (b or 2) end, 4, 9))
local file = io.tmpfile()
file:write(("7\n"):rep(400)); file:seek("set")
local gen = file:lines()  -- (a C closure with a userdata)
print(call(function (...) return random(...) end, 4, 9), call(gen, 4, 9), random(100))
print(call(coroutine.wrap(function () while true do coroutine.yield(2) end end), 4, 9))

-- calls seen by a hook, and an argument evaluated by another call
local calls = 0
debug.sethook(function () calls = calls + 1 end, "c")
for i = 1, 50 do one(3) end
debug.sethook()
print(calls)
randomseed(11)
local t = {}
for i = 1, 300 do t[i] = i end
for i = #t, 2, -1 do local j = random(i) t[i], t[j] = t[j], t[i] end
local h = 0
for i = 1, 300 do h = mix(h, t[random(random(#t))]) end
print(table.concat(t, " ", 1, 20), h)
