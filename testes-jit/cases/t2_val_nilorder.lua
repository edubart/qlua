-- Objects made at the end of a loop list their fields in stock Lua's order also if some were
-- nil when stored, or got nil, before others came (t2.obj.bare, bareitem, newguess, realdue)
collectgarbage "stop"
local function order (o, key)  -- before and after it gets one more
  local s = {}
  for k in next, o do s[#s + 1] = tostring(k) end
  o[key] = 1
  for k in next, o do s[#s + 1] = tostring(k) end
  return table.concat(s, " ")
end
local forms = {
  "o = {1, 2, A = X, B = i, C = i}",
  "o = {A = X, B = i}; o[7] = i",
  "o = {A = X, B = i, C = 1}; o[9] = 1; o.A = 5",
  "o = {A = X, B = i}; o.A = E",
  "o = {A = E, B = 3, [9] = 1, [5] = 1}; o.B = nil",
  "o = {A = i, 1, [1] = X, B = true}; o.A = nil",
  "o = {[3] = i, nil, nil, A = X}; o.B = 1; o[1] = 1",
  "o = {A = i, B = true}; o.A = nil",
}
for w, form in ipairs(forms) do
  local bad = 0
  for q = 1, 80 do
    local names = {A = "a" .. q * 7 % 61, B = "b" .. q, C = "c" .. q * 3 % 50}
    local d = "d" .. q
    local f = load(([[local E = {} return function (n, X)
      local o
      for i = 1, n do FORM end
      return o
    end]]):gsub("FORM", form):gsub("%f[%w][ABC]%f[%W]", names))()
    local x, y = order(f(1, 5), d), order(f(1, nil), d)
    for r = q, q + 7 do
      if r // 4 % 2 == 0 then
        if order(f(9 + r % 20, 5), d) ~= x then bad = bad + 1 end
      elseif order(f(9 + r % 20, nil), d) ~= y then bad = bad + 1 end
    end
  end
  print(w, bad)
end
-- the same when a collection is due just as the object is made
collectgarbage "restart"
collectgarbage("param", "pause", 100)
local bad = 0
for q = 1, 60 do
  local a = "a" .. q
  local f = load(([[return function (n) local o
    for i = 1, n do o = {A = i, b = true, c = 1, e = i}; o.A = nil end
    return o end]]):gsub("A", a))()
  local x = order(f(1), "d")
  for r = 1, 400 do
    if order(f(5), "d") ~= x then bad = bad + 1 end
  end
end
print(bad)
