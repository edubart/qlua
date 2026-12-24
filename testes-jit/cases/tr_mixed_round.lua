-- registers that live over 'next', short concatenations and calls of C functions in one
-- region, and more values than registers
-- needs names
local pc = pcall; local function pcall (...) local a, b, c, d, e, f, g, h, i = pc(...) if not a then b = tostring(b):gsub("^.-lua:", "") end return a, b, c, d, e, f, g, h, i end
local function clash (t, n, s)
  local a, b, c, d, e, f, g = 1, 2, 3, 4, 5, 6.5, 7.25
  local out = {}
  for i = 1, n do
    a = a + b; b = b ~ i; c = c + a % 7; d = d - c; e = e + d // 3; f = f + a * 0.5; g = g - f / 8
    t[i % 8 + 1] = t[(i + 1) % 8 + 1] + a % 5
    for k, v in next, t do e = e + v + k; if v % 3 == 0 then f = f + 1 end end
    local key = "k" .. s .. "z"
    t.x = nil
    out[i % 16 + 1] = key .. (a % 10) .. s
    if a & 3 == e & 3 then d = d + #key end
    local m = math.max(a, b, c); local q = rawget(t, i % 8 + 1); c = c + m % 11 + (q or 0)
    if b < c then b, c = c, b end
    t[i % 8 + 1] = t[i % 8 + 1] + (d & 15)
  end
  return a, b, c, d, e, f, g, table.concat(out, ",")
end
print(pcall(clash, {1, 2, 3, 4, 5, 6, 7, 8}, 700, "qq"))
print(pcall(clash, {1, 2.5, 3, 4, 5.5, 6, 7, 8}, 700, ""))
print(pcall(clash, {1, 2, 3, 4, 5, 6, 7, "x"}, 60, "s"))
print(pcall(clash, {1, 2, 3, 4, 5, 6, 7, 2^53}, 60, "s"))
-- comparisons in memory with the scratch, with an exit in the middle
local function cmp (p, n)
  local r, x1, x2, x3, x4, x5, x6 = 0, 1, 2, 3, 4, 5, 6
  for i = 1, n do
    x1 = x1 + 1; x2 = x2 + x1; x3 = x3 ~ x2; x4 = x4 + (x3 & 255); x5 = x5 | i; x6 = x6 + x5
    if x6 < x4 then r = r + 1 elseif x4 <= x3 then r = r + 2 end
    if x1 == p[i % 4 + 1] then r = r + x6 end
    p[i % 4 + 1] = x1 + x6
    p[x5 & 3] = x4; r = r + p[x5 & 3] % 13
    x2 = x2 // (x5 % 7 + 1); x3 = x3 % (x4 | 1); x4 = x4 << (x6 & 3) >> 1
    if i == p.stop then p[x5 & 3] = "s"; p[i % 4 + 1] = 0.5 end
  end
  return r, x1, x2, x3, x4, x5, x6, p[0], p[1], p[2], p[3], p[4]
end
print(cmp({[0] = 0, 1, 2, 3, 4}, 500)); print(cmp({[0] = 0, 1, 2, 3, 4, stop = 333}, 500))
for r = 1, 5 do print(cmp({[0] = r, 1.5, 2, "3", 4, stop = r * 50}, 300)) end
print(pcall(cmp, {[0] = 0, 1, 2, 3}, 9)); print(pcall(cmp, setmetatable({}, {__index = function (t, k) return k end}), 90))
print(pcall(clash, setmetatable({}, {__index = function (t, k) return 1 end, __newindex = function (t, k, v) rawset(t, k, v // 1) end}), 90, "y"))
