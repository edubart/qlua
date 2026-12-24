-- iterators whose upvalues are locals of the function with the loop: state that
-- they and the loop change, and one that becomes another variable (upvaluejoin)
local count, step, t = 0, 1, {}
for i = 1, 40 do t[i] = i * 3 end
local function iter (s, c)
  c = c + step; count = count + 1
  if c <= #s then return c, s[c] end
end
local r = 0
for n = 1, 60 do
  for k, v in iter, t, 0 do
    r = r + v
    if n == 20 and k == 5 then step = 2 end
    if n == 30 then count = count + 1 end
  end
  if n == 40 then count = count + 0.5; t = {1, 2.5, 3} end
  if n == 50 then local s = {}; for i = 1, 30 do s[i] = i end; t = s end
end
print(r, count, step)

local function other () local a = 100; return function () return a end end
for kind = 1, 2 do
  local a, armed, g, f = 1, false, other(), nil
  local w = setmetatable({}, {__index = coroutine.wrap(function ()
    while true do
      if armed then
        armed = false
        for j = 1, 9 do
          if debug.getupvalue(f, j) == "a" then debug.upvaluejoin(f, j, g, 1) end
        end
      end
      coroutine.yield(1)
    end
  end)})
  f = function (n, c)
    if c >= n then return nil end
    a = a + 1
    if kind == 2 then c = c + w.foo else c = c + 1 end
    a = a + 1
    return c, a
  end
  local s = 0
  for i = 1, 40 do
    if i == 25 then armed = true; if kind == 1 then local _ = w.foo end end
    for k, v in f, 20, 0 do s = s + v end
    if i % 10 == 0 then print(kind, i, s, a, (g())) end
  end
end
