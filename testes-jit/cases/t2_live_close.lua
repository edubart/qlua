-- a variable's last value, which nothing reads any more, before a 'return'
-- that calls '__close': debug.getlocal in there shows it
local function names(lv)
  local s = ""
  for k = 1, 20 do
    local n, v = debug.getlocal(lv + 1, k)
    if not n then break end
    if n:sub(1, 1) ~= "(" and type(v) ~= "table" then s = s .. n .. "=" .. tostring(v) .. " " end
  end
  return s
end
local log
local C = setmetatable({}, {__close = function() log = names(2) end})

local function f(t, x)
  local n, y = 1, 0.5
  local c <close> = C
  for i = 1, #t do n = n + t[i]; y = y + 0.5 end
  n = n * 2; x = x + n; y = y + 1
  return x
end

local function g(t)  -- in the loop
  local n, y = 1, 0.5
  local c <close> = C
  for i = 1, #t do
    n = t[i] + 1; y = y * 2
    if n > 100 then n = n + 1; y = y + 0.25; return i end
  end
end

local function h(t, a)  -- the closing value of a loop; tables made in it
  local n = 1
  for i, x in next, t, nil, a do
    n = x * 2
    local q = {x = n}
    if q.x > 300 then n = n + 1; return i end
  end
end

local t = {}
for i = 1, 150 do t[i] = i end
for k = 1, 60 do f(t, k) end
print(f(t, 1), log)
for k = 1, 60 do g(t) end
print(g(t), log)
t[20] = 500
for k = 1, 60 do h(t, nil) end
print(h(t, C), log)
print(g(t), log)
