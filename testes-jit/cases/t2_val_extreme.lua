-- math.max, min, abs, floor of numbers of either type in the value compiler ('vextreme'),
-- and upvalues: numbers whose type changes, variables that each turn of a loop makes anew
-- for its functions ('vupslot').
do
  local max, min = math.max, math.min
  local function pay(x, y) return max(x - y, 0) end
  local function S(x) return math.type(x) == "float" and ("%.17g f"):format(x) or tostring(x) end
  local nan = 0/0
  local vals = {0, 1, -1, 0.0, -0.0, 0.5, -0.5, 1.0, nan, 1e300, 1 << 53, (1 << 53) + 1, 3, -(1 << 53) - 1, math.huge, math.mininteger}
  local function run(n)
    local s, best, low = 0, 0, math.huge
    for i = 1, n do
      local x = (i * 7 % 13) - 6.5
      s = s + pay(x, 1.5); best = max(best, x); low = min(low, i % 5)
      s = s + max(x, i % 3, 2) + min(1, x, i)
    end
    return S(s), S(best), S(low)
  end
  print(run(200)) print(run(300))
  local function two(a, b, n)
    local r, q, t
    for i = 1, n do r = max(a, b); q = min(a, b); t = max(a, b, 0.25) end
    return r, q, t
  end
  for _, a in ipairs(vals) do for _, b in ipairs(vals) do
    local r, q, t = two(a, b, 40); print(S(r), S(q), S(t))
  end end
end
do
  local abs, floor, ceil, toi, ton, mt = math.abs, math.floor, math.ceil, math.tointeger, tonumber, math.type
  local function S(x) return mt(x) == "float" and ("%.17g f"):format(x) or tostring(x) end
  local t = {}
  for i = 1, 40 do t[i] = i % 3 == 0 and 5 - i or (i - 20.5) / 3 end
  t[7] = -0.0; t[8] = 0; t[9] = 4.0
  local function run(t, n)
    local a, f, c, u, s = 0, 0, 0, 0, 0
    for k = 1, n do for i = 1, #t do
      local x = t[i]
      a = a + abs(x); f = f + floor(x); c = c + ceil(x); u = u + ton(x); s = abs(x) end end
    return S(a), S(f), S(c), S(u), S(s)
  end
  print(run(t, 5)) print(run(t, 9)) t[40] = 3 print(run(t, 3)) t[4] = 1 << 60 print(run(t, 3))
  t[5] = math.mininteger print(run(t, 3)) t[6] = 0/0 print(pcall(run, t, 3) and 1)
  local w = {4, 2.0, 7, 8.0, -3}
  local function ints(n) local s = 0 for k = 1, n do for i = 1, #w do s = s + toi(w[i]) end end return s end
  print(ints(60)) w[2] = 2.5 print((pcall(ints, 60)))
end
do
  local abs, ton = math.abs, tonumber
  local t = {}
  for i = 1, 40 do t[i] = i % 3 == 0 and 5 - i or (i - 20.5) / 3 end
  local function run(t, n)
    local c, m = 0, 0
    for k = 1, n do for i = 1, #t do
      local x = abs(t[i])
      if x > 0 then c = c + 1 end
      if x < -1e10 then m = m + 1 end end end
    return c, m
  end
  print(run(t, 20)) print(run(t, 9)) t[6] = math.mininteger print(run(t, 30)) 
  -- variables of closures
  local function mk(v) return function(x) v = v + x; return v end, function() return v * 2, v end,
    function(x) v = x end end
  local add, get, set = mk(1)
  local function g(n, x) local s = 0.0 for i = 1, n do add(x); local a, b = get(); s = s + a - b end return s, get() end
  print(g(50, 1)) print(g(50, 0.5)) set(3) print(g(50, 2)) set(2.5) print(g(50, 1)) set(7) print(g(50, 1))
  local function h(n) local s = 0 for i = 1, n do set(i % 3 == 0 and i or i / 4); s = s + get(); local _, v = get(); s = s + (math.type(v) == "integer" and 1 or 0) end return s end
  print(h(50)) print(h(70)) set(nil) print((pcall(g, 5, 1))) set(1) print(h(60))
end
do
  local function each(n, f) local s = 0.0 for i = 1, n do s = s + f(i) end return s end
  local function turns(n, m, kind)
    local s, keep = 0.0, {}
    for k = 1, n do
      local h = kind and k or k / 2
      local g = 0
      s = s + each(m, function (x) g = g + 1 return x * h + g end)
      h = h + 1
      s = s + g + each(m, function (x) return x * h end)
      keep[k % 3 + 1] = function () h = h + 1 return h + g end
      if k > 40 then s = s + keep[1]() + keep[2]() end
    end
    for i = 1, 60 do s = s + keep[i % 3 + 1]() end
    return s
  end
  print(turns(60, 5)) print(turns(60, 5, true)) print(turns(200, 3)) print(turns(50, 0, true))
end
