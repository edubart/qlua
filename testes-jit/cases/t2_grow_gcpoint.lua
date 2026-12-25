-- a loop that only makes a table grow (no other object): the collector must run
-- inside the region, also when the item is used after the store
for _, use in ipairs{"if type(i) == 'number' then s = s + 1 end", "if mtype(i) == 'integer' then s = s + 1 end"} do
  local loop = load("local mtype = ... return function (t, n) local s = 0 for i = 1, n do t[i] = i " ..
                    use .. " end return s end")(math.type)
  for r = 1, 2 do
    local now, where = "inside"
    setmetatable({}, {__gc = function () where = now end})
    loop({}, 100000); now = "after"; collectgarbage()
    print(where)
  end
end
do   -- the same for names, whose nodes double
  local names = {}
  for i = 1, 9 do names[i] = "n" .. i end
  local function loop (ts, n)
    local s = 0
    for i = 0, n - 1 do
      ts[i // 9 + 1][names[i % 9 + 1]] = i
      if type(i) == 'number' then s = s + 1 end
    end
    return s
  end
  for r = 1, 3 do
    local ts = {}
    for i = 1, 12000 do ts[i] = {} end
    collectgarbage()
    local now, where = "inside"
    setmetatable({}, {__gc = function () where = now end})
    loop(ts, 108000); now = "after"; collectgarbage()
    print(where)
  end
end
