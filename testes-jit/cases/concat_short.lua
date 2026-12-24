-- concatenation of short strings in one step (shortconcat, ljit_r_load.c;
-- points t1.concat.*): results around 40 bytes, empty strings, numbers, long
-- strings, metamethods, dead slots, the memory it takes
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local rep = string.rep
local abc = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

local function c2 (a, b) return a .. b end
local function c3 (a, b, c) return a .. b .. c end
local function c5 (a, b, c, d, e) return a .. b .. c .. d .. e end

case("sizes", function ()             -- every pair of lengths
  local bad, sum = 0, 0
  for i = 0, 44 do
    local a = abc:sub(1, i)
    for j = 0, 44 do
      local b = abc:sub(-j - 1, -2)
      local r = c2(a, b)
      if #r ~= i + j or r:sub(1, i) ~= a or r:sub(i + 1) ~= b or r ~= table.concat{a, b} then bad = bad + 1 end
      sum = sum + #r
    end
  end
  return bad, sum
end)
case("three", function ()             -- 39 to 42 bytes in all
  local o = {}
  for i = 0, 42, 3 do
    for n = 39, 42 do
      local j = (n - i) // 2
      if j >= 0 then
        local r = c3(abc:sub(1, i), abc:sub(2, j + 1), abc:sub(3, n - i - j + 2))
        o[#o + 1] = r == abc:sub(1, i) .. abc:sub(2, j + 1) .. abc:sub(3, n - i - j + 2) and #r or "bad"
      end
    end
  end
  return table.concat(o, " "), c5("a", "b", "c", "d", "e"), c5("", "", "", "", ""), c5("a", "", "c", "", "e"),
         c5(rep("x", 8), rep("y", 8), rep("z", 8), rep("w", 8), rep("v", 8)),
         c5(rep("x", 8), rep("y", 8), rep("z", 8), rep("w", 8), rep("v", 9)), c2("a\0b", "\0"), #c2("\0", "\0")
end)
case("numbers", function ()
  local o = {}
  for _, x in ipairs{1, -7, 1.0, -0.0, 1e15, 1e100, 2^53, 0.1, 1/0, math.mininteger} do
    o[#o + 1] = c2("n", x); o[#o + 1] = c2(x, "n"); o[#o + 1] = c2(x, x); o[#o + 1] = c3(x, "", x)
  end
  return table.concat(o, " ")
end)
case("others", function (it)
  local mt = {__concat = function (a, b)
    return (type(a) == "table" and "T" or a) .. "+" .. (type(b) == "table" and "T" or b) end}
  local T = setmetatable({}, mt)
  local o = {c2("a", T), c2(T, "a"), c3("a", T, "b"), c3("a", "b", T), c3(T, "a", "b"), c3(T, 1, 2), c2(T, T)}
  for _, x in ipairs{false, "nil", print, {}} do
    o[#o + 1] = select(2, pcall(c2, "a", x ~= "nil" and x or nil)):gsub("0x%x+", "")
    o[#o + 1] = select(2, pcall(c3, "a", x ~= "nil" and x or nil, "b")):gsub("0x%x+", "")
  end
  return table.concat(o, " ")
end)
-- the operands stay in the slots above the result ('__index' is called above
-- the frame of the function)
local function dump (f, ...)
  local o = {}
  f(setmetatable({}, {__index = function ()
    for i = 1, 40 do
      local n, v = debug.getlocal(2, i)
      if n == nil then break end
      o[#o + 1] = type(v) == "table" and "T" or tostring(v)
    end
  end}), ...)
  return table.concat(o, "|")
end
collectgarbage(); collectgarbage("stop")  -- (a collection clears dead slots)
case("dead", function ()
  local function f (t, a, b, c, d) local r = a .. b .. c .. d; local x = t.x; return r end
  local function g (t, a, b) local r = a .. b; local x = t.x; return r end
  return dump(f, "a", "b", "c", "d"), dump(f, "a", "", "c", ""), dump(f, "", "b", "", "d"), dump(f, "a", "b", "", "d"),
         dump(f, "a", 1, 2.0, "d"), dump(f, rep("a", 30), "b", rep("c", 9), ""), dump(g, "a", "b"),
         dump(g, "", "b"), dump(g, "a", ""), dump(g, "a", 5)
end)
-- memory: the same objects are made
collectgarbage()
for r = 1, 3 do
  local t = {}
  for i = 1, 100 do t[i] = "s" .. r .. "_" .. i end
  local u = {}
  for i = 1, 100 do u[i] = false end
  local b = collectgarbage("count")
  for i = 1, 100 do u[i] = t[i] .. "x" end
  for i = 1, 100 do u[i] = t[i] .. "x" end
  for i = 2, 100 do u[i] = t[i] .. t[i - 1] .. "y" end
  print("memory", (collectgarbage("count") - b) * 1024)
end
collectgarbage("restart")
-- collections in the middle
collectgarbage("generational")
local s, n = {}, 0
for i = 1, 30000 do s[i % 50] = "k" .. (i % 97) .. "_" .. "v"; if s[(i * 7) % 50] then n = n + #s[(i * 7) % 50] end end
print("gc", n)
collectgarbage("incremental")
