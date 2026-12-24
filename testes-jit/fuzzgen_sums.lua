-- Random loops over arrays with keys as (y - 1) * w + x: sums and products
-- that come again in a turn, operands that change between them, in branches
-- and in inlined functions.  usage: lua fuzzgen_sums.lua SEED > p.lua
math.randomseed(tonumber(arg[1]) or 1)
local r = math.random
local function pick (t) return t[r(#t)] end
local names = {"x", "y", "z", "w", "u", "g.w", "g.k"}
local function atom () return r(6) == 1 and tostring(r(0, 3)) or pick(names) end
local function key ()
  local k = r(8)
  if k <= 3 then return ("(%s - %d) * %s + %s"):format(pick(names), r(0, 2), pick(names), atom())
  elseif k <= 5 then return ("%s + %s"):format(pick(names), pick(names))
  elseif k == 6 then return ("%s * %s"):format(pick(names), pick(names))
  elseif k == 7 then return ("%s + %s + %d"):format(pick(names), pick(names), r(-2, 2))
  else return ("%s * %s + %s * %s"):format(pick(names), pick(names), pick(names), atom()) end
end
local keys = {}
for i = 1, r(1, 3) do keys[i] = key() end
local function item ()
  local k = r(10) == 1 and key() or pick(keys)
  local n = r(4)
  if n == 1 then return ("get(g, %s, %s)"):format(pick(names), pick(names)) end
  return ("t[(%s) & 255]"):format(k)
end
if r(2) == 1 then  -- (keys without '&', in an array large enough)
  item = function ()
    if r(5) == 1 then return ("get(g, %s, %s)"):format(pick(names), pick(names)) end
    return ("t[%s]"):format(r(10) == 1 and key() or pick(keys))
  end
end
local function stat (d)
  local n = r(17); if n > 14 then n = 14 end
  local p = ("  "):rep(d)
  if n <= 4 then print(("%ss = s + %s"):format(p, item()))
  elseif n <= 7 then local a = item(); while a:sub(1, 3) == "get" do a = item() end
    print(("%s%s = %s %s 1"):format(p, a, r(3) == 1 and item() or a, pick{"+", "-", "+", "*"}))
  elseif n == 8 then print(("%s%s = (%s + %d) %% 7"):format(p, pick{"z", "u", "w", "g.w", "g.k"}, pick(names), r(0, 3)))
  elseif n == 14 then  -- (an operand changes between two uses of a key)
    local k = pick(keys)
    print(("%ss = s + t[%s]"):format(p, k))
    print(("%s%s = %s"):format(p, pick{"z", "u", "w", "z"}, pick{"y", "x & 3", "z ~ 1", "w ~ 2", "u ~ 3"}))
    print(("%ss = s + t[%s]; t[%s] = t[%s] + 1"):format(p, k, k, k))
  elseif n == 9 then print(("%ss = s + %s * %s"):format(p, pick(names), pick(names)))
  elseif n == 10 then print(("%sset(g, %s, %s, %s)"):format(p, pick(names), pick(names), pick{"s % 9", "x", "0.5"}))
  elseif n == 11 and d < 5 then
    print(("%sif %s %% %d == %d then"):format(p, pick(names), r(2, 9), r(0, 1)))
    for _ = 1, r(2) do stat(d + 1) end
    if r(3) == 1 then print(p .. "else"); stat(d + 1) end
    print(p .. "end")
  elseif n == 12 and r(3) == 1 then print(("%sz = z %s"):format(p, pick{"+ 0.0", "| 0", "// 1"}))
  elseif n == 13 then print(("%slocal q = %s; s = s + t[(q) & 255]; z = q %% 5"):format(p, pick(keys)))
  else print(("%ss = s %% 1000003"):format(p)) end
end
print [[
local t = {}
for i = 0, 700 do t[i] = i end
local g = {w = 3, k = 2, d = {}}
for i = 0, 700 do g.d[i] = i * 0.5 end
local function get (o, x, y) return o.d[(y - 1) * o.w + x] or 1 end
local function set (o, x, y, v) o.d[(y - 1) * o.w + x] = v end
local u = 2
local function f (n, w, z)
  local s = 0
  for y = 1, 5 do
    for x = 1, n do]]
for _ = 1, r(3, 8) do stat(3) end
print [[
    end
  end
  return s
end
for i = 1, 60 do
  local ok, m = pcall(f, 12 + i % 5, i % 6 + 1, i % 4)
  if i % 10 == 0 or not ok then print(i, ok, m) end
end
local c = 0
for i = 0, 700 do c = c + (t[i] or 0) * (i % 13) + (g.d[i] or 0) end
print(c, u, g.w, g.k)]]
