-- Rare forms that the region compiler refuses or takes by a way of its own: each loop
-- gives the same results as in the interpreter
local function run(name, f, ...)
  local r = {}
  for i = 1, 30 do r = table.pack(pcall(f, 60, ...)) end
  for i = 1, r.n do r[i] = tostring(r[i]):gsub("^.-:%d+: ", "") end
  print(name, table.concat(r, " ", 1, r.n))
end

-- divisors 0 and -1, functions with one argument
run("fmod", function (n)
  local s = 0
  for i = 1, n do s = s + math.fmod(i, -1) + math.fmod(-i, 7) + math.max(i) - math.min(i) end
  return s
end)
run("fmod 0", function (n) local s = 0 for i = 1, n do s = s + math.fmod(i, 0) end return s end)
run("min of nothing", function (n) for i = 1, n do math.min(i, i * 0.5) math.max(1.5, i) end end)

-- loops over 'ipairs' whose number is not an integer, or with a third value
local iter = ipairs{}
for _, v in ipairs{0, 1.0, "0"} do
  run("ipairs from", function (n, t, v)
    local s = 0
    for j = 1, n // 10 do
      for i, x in iter, t, v do s = s + i * (x == true and 1 or #tostring(x)) end
    end
    return s
  end, {1, 2.5, "a", true}, v)
end
run("ipairs to be closed", function (n, t)
  local s, closed = 0, 0
  local c = setmetatable({}, {__close = function () closed = closed + 1 end})
  for j = 1, n // 10 do for i, x in iter, t, 0, c do s = s + i end end
  return s, closed
end, {1, 2, 3})
run("ipairs of three", function (n, t)
  local s = 0
  for j = 1, n // 10 do for i, x, y in ipairs(t) do s = s + i + x + (y or 0.5) end end
  return s
end, {1, 2, 3})
run("ipairs of a new table", function (n)
  local s = 0
  for j = 1, n do for i, x in ipairs({j, 2, j + 0.5}) do s = s + i * x end end
  return s
end)

-- 'pairs' with more or other arguments
run("pairs", function (n, t)
  local s = 0
  for j = 1, n // 5 do
    for k, v in pairs(t, 1) do s = s + v end
    for k, v in pairs(t) do s = s + #k end
  end
  return s
end, {a = 1, b = 2.5})
run("pairs of nil", function (n, t)
  local s = 0
  for j = 1, n do for k in pairs(j < n and t or nil) do s = s + 1 end end
  return s
end, {a = 1})

-- a jump back out of a 'for ... in': the loop ends beyond that jump
run("back out", function (n, t)
  local s, i = 0, 0
  ::top::
  i = i + 1
  for k, v in next, t do
    s = s + v
    if i < n then goto top end
  end
  return s, i
end, {5, 6})

-- limits and steps of loops
run("limits", function (n, big, step)
  local s = 0
  for j = 1, n do
    for i = 1, 1e18 do if i > 3 then break end s = s + i end
    for i = 1, big do if i > 3 then break end s = s + i end
    for i = 5, 1, step do s = s + i end
    for i = 3.5, 1 do s = s + i end
  end
  return s
end, 1e300, -2)
run("steps", function (n, a)
  local s = 0
  for j = 1, #a do for i = 0, a[j] * 4, a[j] do s = s + i + 1 end end
  return s
end, {1, 2, -1, 3, -2, 1, -3, 5})

-- many bytes, results that nobody wants
local text = ("abcdefghij"):rep(20)
run("bytes", function (n)
  local s = 0
  for i = 1, n do
    local a, b, c, d, e, f, g, h, k, l = text:byte(i, i + 9)
    local m, o = text:byte(i, i + 150)
    local p, q, r = text:byte(-2, -1)
    s = s + a + b + c + d + e + f + g + h + k + l + m + o + p + q + (r or 1)
    text:byte(i)
  end
  return s
end)
run("find", function (n)
  local s = 0
  for i = 1, n do
    local a, b, c, d, e, f, g, h, k, l = text:find("(a)(b)(c)(d)(e)(f)(g)(h)", i)
    s = s + a + b + #c + #k + #l
  end
  return s
end)

-- objects without use: compared, with an '__eq', their metatable taken away, in lists
local eq = {__eq = function (a, b) return a.x == b.x end}
run("objects", function (n)
  local s = 0
  for i = 1, n do
    local a, b, c = {x = i}, {x = i}, setmetatable({x = i % 7}, eq)
    local d = setmetatable({x = 3}, eq)
    if a == b then s = s + 1000 end
    if a == a then s = s + 1 end
    if a == nil or c == eq then s = s + 1000 end
    if c == d then s = s + 10 end
    if c ~= c then s = s + 1000 end
    setmetatable(c, nil)
    if c == d then s = s + 100 end
    setmetatable(a, nil)
    local e = setmetatable({x = 1}, {__index = d})
    s = s + e.x + #{a, b, select(2, i, i)}
  end
  return s
end)
run("raw", function (n, t)
  local s = 0
  local long = ("k"):rep(50)
  for i = 1, n do
    s = s + rawget(t, "x") + rawget(t, long) + rawget(t, 1) + (rawget(t, "none") or 1)
    s = s + rawget({x = i}, "x")
  end
  return s
end, setmetatable({5, x = 1, [("k"):rep(50)] = 3}, {__index = {none = 50}}))

-- operands and callees of other kinds
run("order of", function (n, a) local s = 0 for i = 1, n do if a[i % 2 + 1] < a[1] then s = s + 1 end end return s end,
    {true, false})
run("power", function (n) local s = 0 for i = 1, n do s = s + (i % 3 .. "") ^ 2 + 2 ^ (i % 3 .. "") end return s end)
run("method of", function (n, a)
  local s = 0
  for i = 1, n do local o = a[i % 2 + 1] s = s + o:len() end
  return s
end, {"abc", {len = function () return 7 end}})
run("random", function (n)
  local s = 0
  for i = 1, n do
    local a, b, c = math.random(1.0, 1), math.random(3, 3.0), math.random(1)
    s = s + a + b + c
  end
  return s
end)

-- functions that 'pcall' calls: with closures, '...', and other 'pcall's
run("pcall", function (n)
  local s = 0
  local function clos(x) return (function () return x end)() end
  local function vari(...) return select("#", ...) end
  local function again(x) local ok, v = pcall(vari, x, x) return v end
  local function bad(x) if x % 9 == 0 then error("e", 0) end return x end
  for i = 1, n do
    local _, a = pcall(clos, i)
    local _, b = pcall(vari, i, i)
    local _, c = pcall(again, i)
    local ok, d = pcall(pcall, bad, i)
    local _, e = pcall(bad, i)
    s = s + a + b + c + (d and 1 or 2) + (e == "e" and 5 or e)
  end
  return s
end)

-- quotients rounded down: divisors that are 0, negative, no integers, or too large
run("floor of quotients", function (n, k)
  local s, floor = 0, math.floor
  for i = 1, n do
    s = s + floor(i / 7) + floor(i / -7) + floor(i / 2.5) + floor(i / 1e300) + floor(i / 2^60)
          + floor(i / k)
  end
  return s
end, 9)
run("floor of inf", function (n) local s = 0 for i = 1, n do s = math.floor(i / 0) end return s end)

-- results of the string library tested in conditions; arguments of other kinds
run("find in conditions", function (n, plain)
  local s, t = 0, "a,b;c"
  for i = 1, n do
    if t:find(",") then s = s + 1 end
    if not t:find("x", 1, plain) then s = s + 1 end
    local p = 1
    while t:find("%a", p) do p = t:find("%a", p) + 1 end
    local a = t:match("(%a);")
    if a then s = s + #a end
    if t:match("x") or t:find(";", 1, i % 2 == 0) == 4 then s = s + p end
    t:find("b")
  end
  return s
end, true)

-- tables that were made elsewhere get a metatable, or lose it
run("setmetatable", function (n, t, mt)
  local s = 0
  for i = 1, n do
    setmetatable(t, mt); s = s + t.none
    setmetatable(t, nil); s = s + (t.none or 1)
    local u = setmetatable({x = i}, i % 2 == 0 and mt or nil)
    s = s + (u.none or 2) + (getmetatable(u) == mt and 1 or 0)
    s = s + rawget(t, "a name of more than forty characters, no short string")
  end
  return s
end, {["a name of more than forty characters, no short string"] = 4}, {__index = {none = 7}})
