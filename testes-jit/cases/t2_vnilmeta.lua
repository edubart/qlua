-- a nil that was just stored is read or written again, in tables with metamethods too
local log
local MT = {__index = function (_, k) log[#log + 1] = "get" .. k; return 0.25 end,
            __newindex = function (t, k, v) log[#log + 1] = "set" .. k .. "=" .. v; if #log % 3 == 0 then rawset(t, k, v) end end}
local function f2 (a, b, n)
  local s, z, j = 0.0, nil, 2
  for i = 1, n do
    s = s + a[j - 1]; a[i] = z; a[j - 1] = s * 0.5
    a[i] = a[i] * 0.5
  end
  return s
end
local function new (n)
  local t = {}
  for i = 1, n do t[i] = i end
  return t
end
for r = 1, 44 do
    log = {}
    local a, b = new(12), new(12)
    if r % 3 == 0 then setmetatable(a, MT) end
    print(r, pcall(f2, a, b, 9))
    print(table.concat(log, " "))
end
-- the same for a store after that nil
local function f3 (a, n)
  for i = 1, n do a[i] = nil; a[i] = i * 0.5 end
end
for r = 1, 44 do
  log = {}
  local a = new(9)
  if r > 30 then setmetatable(a, MT) end
  print(r, pcall(f3, a, 9))
  print(table.concat(log, " "))
end
