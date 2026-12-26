-- an inlined function gets nil for an operand: where that way is taken after all, it is
-- the error of stock Lua, or the metamethod that nil has by then
local s = 0
local function call (l, x, y) for i = 1, #l do l[i](x, y) end end
local ops = {
  function (x, y) s = s + y end, function (x, y) s = s + y * x end,
  function (x, y) s = s + (y - 1) end, function (x, y) s = s + -y end,
  function (x, y) s = s + #y end, function (x, y) s = s + y.n end,
  function (x, y) s = s + y[1] end, function (x, y) s = s + y[x] end,
  function (x, y) s = s + y:m(x) end}
local vals = {2, 3, 4, 5, "six", {n = 7}, {8}, {9, 9, 9}, {m = function (_, x) return x end}}
local one = {function (x) s = s + x end}

for k, op in ipairs(ops) do
  local both, l = {one[1], op}, nil
  local function run (n, late)
    for i = 1, n do
      call(both, i % 3 + 1, vals[k])
      l = i == late and both or one
      call(l, i % 3 + 1)  -- (with 'both': y is nil)
    end
  end
  s = 0
  run(100, 0); print(k, s)
  print(pcall(run, 100, 60)); print(s)
  debug.setmetatable(nil, {__add = function () return 1 end, __mul = function () return 2 end,
    __sub = function () return 3 end, __unm = function () return 4 end,
    __len = function () return 5 end,
    __index = function (_, key) return key == "m" and function () return 6 end or 7 end})
  run(100, 60); print(s)
  debug.setmetatable(nil, nil)
end

-- an object with a metamethod for nil is no error
local mt = {}
mt.__add = function (a, b) return (a or b).n + (b and 1 or 2) end
local obj = setmetatable({n = 3}, mt)
local function plus (a, b) return a + b end
local function run (n)
  local s = 0
  for i = 1, n do s = s + plus(obj, nil) + plus(nil, obj) end
  return s
end
for _ = 1, 4 do print(run(200)) end
