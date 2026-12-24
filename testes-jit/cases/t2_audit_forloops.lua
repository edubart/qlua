-- float/int for loops at the edges, in functions run many times
local MX, MN = math.maxinteger, math.mininteger
local function f1(a, b, c)
  local s, n = 0, 0
  for i = a, b, c do
    s = s + i * 0.5; n = n + 1
    if n > 40 then break end
  end
  return s, n
end
local function f2(a, b, c)   -- nest: inner loop
  local cnt2 = 0
  local s = 0
  for j = 1, 3 do
    for i = a, b, c do
      s = s + i; cnt2 = cnt2 + 1; if s ~= s or cnt2 > 50 then break end
      if i > 1e300 then break end
    end
    s = s + j
  end
  return s
end
local function f3(a, b, c)
  local s = 0
  local cnt = 0
  for i = a, b, c do s = s ~ i; cnt = cnt + 1; if cnt > 30 then break end end
  return s, cnt
end
local cases = {
  {1, 10, 1}, {1, 10, 0.3}, {0.1, 1, 0.1}, {1, 2^53, 2^52}, {2^53 - 2, 2^53 + 4, 1},
  {MX - 5, MX, 1}, {MX - 5, MX, 2}, {MX - 5, MX, 3}, {MN + 5, MN, -1}, {MN + 5, MN, -3},
  {MX - 2, 1/0, 1}, {MN + 2, -1/0, -1}, {1, 0/0, 1}, {1, 3.7, 1}, {1, -3.7, -1},
  {3, 2.5, 1}, {-3, -2.5, -1}, {1, 1e300, MX}, {MX, MX, 1}, {MN, MN, -1},
  {1, 2^63, 1 << 60}, {1, -2^63, -(1 << 60)}, {0, 9.5, 2}, {0.0, 3, 1}, {-0.0, 0, 1},
  {1, 5, 1.0}, {1.0, 5, 1}, {MX - 1, MX + 0.0, 1}, {1, MN + 0.0, -1}, {5, 1, -1.5},
  {1, 10, 2^62}, {MN, MX, MX}, {MN, MX, 2^62}, {0, MX, MX}, {-1, MN, MN},
  {1, 3, "1"}, {"1", 3, 1}, {1, "3", 1}, {1, 3, 0}, {1.0, 3, 0.0}, {1, 3, -0.0}, {1, 3, 0/0},
  {2^63, 2^63 + 2^11, 2^11}, {-2^63, -2^63 + 2^12, 2^11}, {1e308, 1/0, 1e308},
  {3, 1, MN}, {MN, 0, MN}, {MX, 0, MN},
}
for rep = 1, 3 do
  for k, c in ipairs(cases) do
    for _, f in ipairs{f1, f2, f3} do
      local ok, a, b = pcall(f, c[1], c[2], c[3])
      print(rep, k, ok, a, b)
    end
  end
end
-- integer loop with float limit near 2^63, accumulating in float
local function g(lim)
  local last
  for i = MX - 3, lim do last = i end
  return last, math.type(last)
end
for _, l in ipairs{2^63, 2^63 - 1024, 9.2233720368547748e18, -2^63, 0/0, 1/0, MX + 0.0} do
  for r = 1, 3 do print(pcall(g, l)) end
end
