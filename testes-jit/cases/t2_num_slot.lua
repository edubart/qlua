-- tier 2: a load of an integer or a float as a float ('numload') from a table that
-- got no register: all passes choose the same way, whatever registers there are.
-- (They did not, and a loop with three such numbers got no further version.)
-- decide: rejected 0;
local function solve (a, b, c, d, x, n)  -- a tridiagonal system
  local cp, dp = {}, {}
  cp[1] = c[1] / b[1]
  dp[1] = d[1] / b[1]
  for i = 2, n do
    local m = b[i] - a[i] * cp[i - 1]
    cp[i] = c[i] / m
    dp[i] = (d[i] - a[i] * dp[i - 1]) / m
  end
  x[n] = dp[n]
  for i = n - 1, 1, -1 do x[i] = dp[i] - cp[i] * x[i + 1] end
end
local N = 40
local lower, diag, upper, d, x = {}, {}, {}, {}, {}
for i = 1, N do
  local edge = i == 1 or i == N or i % 7 == 0
  lower[i] = edge and 0 or -0.75
  diag[i] = edge and 1 or 2.5
  upper[i] = edge and 0 or -0.75
end
for round = 1, 200 do
  for i = 1, N do d[i] = (i * round % 5 < 2) and i or i + 0.25 end
  solve(lower, diag, upper, d, x, N)
  if round % 50 == 0 then
    local s = 0
    for i = 1, N do s = s + x[i] end
    print(round, string.format("%a %a %a", s, x[1], x[N]), math.type(d[N]))
  end
end
-- a string and a missing item where a number was
for _, v in ipairs{"0.5", false} do
  local old = lower[9]
  lower[9] = v or nil
  print(pcall(solve, lower, diag, upper, d, x, N))
  print(x[9], x[N])
  lower[9] = old
end
