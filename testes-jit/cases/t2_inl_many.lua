-- tier 2: more methods at one call than are remembered (MAXFNS), in guesses
-- that depend on others ('addfn' wrote past its array)
local function class(m) local c = {m1 = m}; c.__index = c; return c end
local C = {class(function(s, a) return a + 1 end), class(function(s, a) return s.x + a end),
  class(function(s, a) return a * 2 end), class(function(s, a) return s.x * a end),
  class(function(s, a) return a - 1 end), class(function(s, a) return a // 2 end),
  class(function(s, a) return -a end), class(function(s, a) return a - s.x end)}
local O = {}
for i = 1, 8 do O[i] = setmetatable({x = i}, C[i]) end
local function many(n)
  local s = 0
  for i = 1, n do
    local o = O[i % (i < 40 and 1 or i < 80 and 2 or i < 120 and 3 or i < 160 and 4 or i < 200 and 5 or 8) + 1]
    s = s + o:m1(o:m1(2))
    s = s + o:m1(i) * 2 + o:m1(s)
    s = s + o:m1(s) + math.max(o:m1(1), o:m1(s))
    s = s % 99991
  end
  return s
end
for r = 1, 20 do print(many(100 * r)) end
