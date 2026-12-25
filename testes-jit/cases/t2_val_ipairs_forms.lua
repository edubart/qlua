-- The value compiler: ipairs(t) that is not the iterator of its loop, loops over
-- ipairs with more than two variables, and math.max and math.min of one argument
do
  local t = setmetatable({10, 20, 30}, {__close = function () end})
  for _ in ipairs(t) do end
  local function f (_, c)
    if type(c) ~= "number" then c = 0 end
    if c < 5 then return c + 1 end
  end
  local function k (n)
    local s = 0
    for _ = 1, n do for _ in f, 7, ipairs(t) do s = s + 1 end end
    return s
  end
  print(k(50), k(50), k(50))
end
do
  local t = {1, 2, 3}
  local function k (n, w)
    local s = 0
    for j = 1, n do
      if j == w then for _ in next, ipairs(t) do s = s + 1 end end
      s = s + 1
    end
    return s
  end
  for _ = 1, 100 do k(20, 0) end
  print(pcall(k, 20, 9))  -- (the table is no value to close)
end
do
  local function h (t)
    local s = 0
    for _, _, x, y in ipairs(t) do x = (x or 0) + 1; s = s + x + (y or 1); y = 5 end
    return s
  end
  local t = {} for i = 1, 200 do t[i] = i end
  for _ = 1, 4 do io.write(h(t), " ") end
  print()
end
do
  local function f (a, n) local r = 0 for _ = 1, n do r = math.max(a) end return r end
  local function g (a, n) local r = 0 for _ = 1, n do r = math.min(a) end return r end
  for i = 1, 100 do f(i, 10) g(i + 0.5, 10) end
  print(f(7, 10), g(7.5, 10), pcall(f, "x", 10))
end
