-- The value compiler: an item or field that was just set to nil is read or written
-- again, so that the table's metamethods count (these were not called)
local cnt = 0
local MT = {__newindex = function () cnt = cnt + 1 end,
            __index = function () cnt = cnt + 1 return 7 end}
local INH = {__index = {11, 12, 13, x = 14}}
local function w (a, n, j) for _ = 1, n do a[j] = nil a[j] = 0.5 end return rawget(a, j) end
local function r (a, n, j)
  local s = 0
  for _ = 1, n do a[j] = nil local v = a[j] if v then s = s + v end end
  return s
end
local function c (a, n) for _ = 1, n do a[2] = nil a[2] = 0.5 end return rawget(a, 2) end
local function f (a, n) for _ = 1, n do a.x = nil a.x = 0.5 end return rawget(a, "x") end
local function g (a, n)
  local s = 0
  for _ = 1, n do a.x = nil local v = a.x if v then s = s + v end end
  return s
end
local function b (a, n, j) for _ = 1, n do a[j] = nil a[j] = true end return rawget(a, j) end
for i, F in ipairs{w, r, c, f, g, b} do
  for k = 1, 12 do
    local a = {1.5, 2.5, 3.5, x = 1}
    if k > 3 and k % 3 == 0 then setmetatable(a, MT) elseif k > 3 and k % 3 == 1 then setmetatable(a, INH) end
    cnt = 0
    print(i, k, F(a, 5, 2), cnt)
  end
end
