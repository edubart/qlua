-- s:byte(i, j) with ends so far apart that their difference overflows (the asan build
-- stops at such a one in the compiler)
local s = "abcdef"
local lo, hi = math.mininteger, math.maxinteger
local function run (body)
  local f = load("local s, n = ... local c, x, y = 0 for i = 1, n do " .. body ..
                 " c = c + (x or 1) + (y or 2) end return c")
  for _ = 1, 4 do io.write(tostring(f(s, 60)), " ") end
  print()
end
for _, b in ipairs{lo, lo + 1, 0} do
  for _, e in ipairs{hi, hi - 1, 0, -1} do
    run(("x, y = s:byte(%s, %d)"):format(b == lo and "math.mininteger" or b, e))
    run(("x, y = s:byte((i %% 3 + 1) + %s, (i %% 3 + 1) + %d)"):format(
        b == lo and "math.mininteger" or b, e))
  end
end
run "x, y = s:byte(math.maxinteger, math.mininteger)"
run "local k = i % 3 - 2; x, y = s:byte(k + math.maxinteger, k + math.mininteger + 1)"
run "local k = i % 3; x, y = s:byte(k, k + 1)"
