-- concatenation in one step (shortconcat, ljit_r_load.c; points t1.concat.*):
-- results around 40 and 240 bytes, empty strings, numbers, long strings,
-- metamethods, dead slots, the memory it takes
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
case("long", function ()              -- 236 to 244 bytes in all
  local bad, sum = 0, 0
  for i = 0, 244, 4 do
    for n = 236, 244 do
      local a, b = abc:rep(5):sub(1, i), abc:rep(5):sub(-(n - i))
      if i >= n then b = "" end
      local r, q = c2(a, b), c3(a, 1234, b)
      if r ~= table.concat{a, b} or q ~= table.concat{a, "1234", b} or c3(a, b, 0.5) ~= r .. "0.5" then bad = bad + 1 end
      sum = sum + #r + #q
    end
  end
  local l = rep("l", 100)             -- the same object, not a copy
  local p = string.format("%p", l)
  return bad, sum, string.format("%p", c2(l, "")) == p, string.format("%p", c2("", l)) == p, c3(l, "", l) == l .. l,
         c5(rep("m", 220), rep("n", 230), rep("o", 240), rep("p", 210), rep("q", 200))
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
-- numbers, which are written straight into the result: around 40 bytes
-- (t1.concat.len), with empty strings, and before what has a metamethod
case("numbers", function ()
  local bad, n = 0, 0
  local nums = {0, -1, 7, 1234567, math.mininteger, math.maxinteger, 0.5, -0.0, 1e15, 1e100,
                -1.7976931348623157e308, 2.2250738585072014e-308, 1 / 3, 1 / 0, -1 / 0, 3.0}
  for i = 0, 41 do
    local a = rep("x", i)
    for j, v in ipairs(nums) do
      local w, r = nums[j % #nums + 1], tostring(v)
      if c2(a, v) ~= a .. r or c2(v, a) ~= r .. a or c3(v, a, w) ~= r .. a .. tostring(w)
         or c3(a, v, "") ~= a .. r or c5(a, v, w, "-", v) ~= a .. r .. tostring(w) .. "-" .. r
         then bad = bad + 1 end
      n = (n * 31 + #c5(v, w, a, v, w) + #(v .. "")) % 1000003
    end
  end
  local mt = setmetatable({}, {__concat = function (a, b)
    return (type(a) == "table" and "T" or math.type(a) or a) .. "+" .. (type(b) == "table" and "T" or math.type(b) or b) end})
  return bad, n, c3(1, 2, mt), c3(mt, 1, 2), c3(1, mt, 2.5), c5(1, 2.5, "a", mt, 3), pcall(c3, 1, 2, nil), pcall(c3, 1, {}, 2)
end)
-- memory: the same objects are made
collectgarbage()
for r = 0, 3 do  -- (round 0 lets the table of strings grow)
  local t = {}
  for i = 1, 100 do t[i] = "s" .. tostring(r) .. "_" .. tostring(i) end
  local u = {}
  for i = 1, 100 do u[i] = false end
  local b = collectgarbage("count")
  for i = 1, 100 do u[i] = t[i] .. "x" end
  for i = 1, 100 do u[i] = t[i] .. "x" end
  for i = 2, 100 do u[i] = t[i] .. t[i - 1] .. "y" end
  if r > 0 then print("memory", (collectgarbage("count") - b) * 1024) end
end
collectgarbage("restart")
-- collections in the middle
collectgarbage("generational")
local s, n = {}, 0
for i = 1, 30000 do s[i % 50] = "k" .. (i % 97) .. "_" .. "v"; if s[(i * 7) % 50] then n = n + #s[(i * 7) % 50] end end
print("gc", n)
collectgarbage("incremental")

-- many long numbers: the text of each has to be followed by the check of the
-- length, as the next one is written behind it (point t1.concat.len)
do
  local function cat (a, b) return a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b end
  for i = 1, 100 do
    local s = cat(i / 7 + 1e-7, -i / 3e100)
    if i % 33 == 0 then print(#s, s) end
  end
end
-- short strings, each of which fits while all together do not, by far
do
  local a, b, n = rep("a", 40), rep("b", 39), 0
  local function cat (a, b)
    return a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b ..
           a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b .. a .. b
  end
  for i = 1, 100 do if cat(a, b) == rep(a .. b, 16) then n = n + 1 end end
  print(n)
end
