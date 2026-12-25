-- a library function called three functions deep inside an inlined pcall: its
-- check of the room counts five CallInfos (without the template the region was
-- rejected)
-- decide: rejected 0;
local floor, pcall = math.floor, pcall
local function f3 (x) return floor(x / 3) end
local function f2 (x) return f3(x) + 1 end
local function f1 (x) return f2(x) + 1 end
local function run (n)
  local s = 0
  for i = 1, n do
    local ok, r = pcall(f1, i)
    s = ok and s + r or -1
  end
  return s
end
local s = 0
for i = 1, 60 do s = s + run(100) end
print(s, pcall(run, "x"))
-- few CallInfos and little stack: new coroutines, and after collections
for i = 1, 10 do
  s = s + coroutine.wrap(function (n)
    local r = run(n)
    collectgarbage(); collectgarbage()
    return r + run(n)
  end)(50 + i)
end
-- near the end of a deep stack
local function deep (n) if n == 0 then return run(20) end local r = deep(n - 1); return r end
for i = 1, 60 do s = s + deep(i * 3) end
print(s, (select(2, pcall(f1, {})):gsub("^.-:%d+: ", "")))
-- a coroutine that has made just some CallInfos: enough for the region, but not
-- for the library function
local function make (n) if n > 0 then make(n - 1) end end
for k = 0, 8 do
  print(k, coroutine.wrap(function () make(k); return run(30) end)())
end
