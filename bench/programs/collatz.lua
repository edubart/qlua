--@ numeric small=3000
-- The longest Collatz chain that starts below N (problem 14 of Project
-- Euler; LuaJIT has it as 'euler14'), without a cache and then with one, and
-- the sum of the decimal digits of the largest members.
-- Integer division is '//' in Lua 5.3 and later; elsewhere '/', which is exact
-- here: only the operator differs.

local source = [[
local N = ...

local function longest(n)
  local best, start, peak, digits = 0, 0, 0, 0
  for i = 1, n do
    local j, len, top = i, 1, i
    while j ~= 1 do
      if j % 2 == 0 then
        j = j // 2
      else
        j = 3 * j + 1
        if j > top then top = j end
      end
      len = len + 1
    end
    if len > best then best, start = len, i end
    if top > peak then
      peak = top
      while top > 0 do
        local d = top % 10
        digits = digits + d
        top = (top - d) // 10
      end
    end
  end
  return best, start, peak, digits
end

local function longest_cached(n)
  local cache = { 1 }
  local best, start = 1, 1
  for i = 2, n do
    local j, len = i, 0
    while j >= i do
      if j % 2 == 0 then j = j // 2 else j = 3 * j + 1 end
      len = len + 1
    end
    len = len + cache[j]
    cache[i] = len
    if len > best then best, start = len, i end
  end
  return best, start
end

local best, start, peak, digits = longest(N)
local best2, start2 = longest_cached(4 * N)
print(string.format("collatz %d %d %d %d %d %d", best, start, peak, digits, best2, start2))
]]

if not math.type then source = source:gsub("//", "/") end
assert((loadstring or load)(source))(tonumber(arg and arg[1]) or 300000)
