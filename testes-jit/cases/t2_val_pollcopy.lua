-- a loop exchanges two variables of any type, and a hook arrives at the end of a turn
-- (half of the seeds of mode fN set one there): the interpreter goes on with them
-- exchanged once.  And a check that fails where a loop over 'ipairs' gets its variables
-- (one seed of 500): that turn is not lost
local function run (f, x, n)
  for i = 1, 6 do local r = {f(n, x)}; print(type(r[1]), type(r[2]), r[1], r[2], #r) end
end
run(function (n, t)
  local a, b = t[1], t[2]
  local i = 0
  while i < n do a, b = b, a; i = i + 1 end
  return a, b
end, {"x", 2.5}, 21)
local function f (a, n, l)
  local s = 0
  for i = 1, n do
    local z = i
    for _, u in ipairs(a) do s = s + u.x + z z = l end
  end
  return s
end
for r = 1, 5 do print(f({{x=1}, {x=2}}, 12, 0.5), f({}, 5, 1.5)) end
