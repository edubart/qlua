-- regions: sums that wait, known items, builtins, globals of inlined callees,
-- shifts and loops without registers, all in the same loops
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%.12g", t[i]) or tostring(t[i]) end
  return table.concat(t, " ")
end
local function mk (n, k) local t = {}; for i = 1, n do t[i] = i * k end; return t end
local realassert, realsin = assert, math.sin
local floor, exp, max = math.floor, math.exp, math.max
function gfun (t, i) assert(i > 0, "small"); return t[i + 1] + math.sin(i) end  -- (globals in a leaf)
-- the key is an argument and a result of 'assert', and of functions
local function keys (t, n)
  local s = 0.0
  for i = 1, n do
    local j = assert(i + 1, "no")
    t[j] = t[j] + exp(i * -0.5)
    local k = max(j + 1, 2)
    t[k] = t[k] * 0.5; assert(t[k], t); t[k] = t[k] + 1
    s = s + gfun(t, k - 1) + t[floor(k + 0.5)]
    t[j] = s * 1e-3
  end
  return s
end
-- more integers than registers: the loop's index in its slot, keys from it
local function many (t, n, a, b, c, d, e, f)
  local s = 0.0
  for i = 1, n do
    a = a ~ (b << 3) & 0xff; b = b + (c >> 1); c = c ~ d; d = d + (e << 2) & 0xffff
    e = e + f; f = f ~ (a >> 2); s = s + t[i + 1] + t[i]
    t[i] = s * 0.25; t[i + 1] = t[i + 1] + (i & 3) + (a & 1)
    t[(a & 7) + 1] = t[(b & 7) + 1] + sqrt((c & 7) + d % 5)
    t[i] = t[i] + 1
  end
  return s, a, b, c, d, e, f
end
sqrt = math.sqrt
local function run (name, f, ...)
  for r = 1, 60 do f(mk(24, 0.5), 20, ...) end
  local t = mk(24, 0.5)
  print(name, show(select(2, pcall(f, t, 20, ...))), show(table.unpack(t)))
  t = mk(24, 0.5); t[9] = nil
  print(name, (show(select(2, pcall(f, t, 20, ...))):gsub("table: 0x%x+", "table")), show(table.unpack(t, 1, 24)))
  t = mk(24, 0.5); t[12] = 7
  print(name, show(select(2, pcall(f, t, 24, ...))), show(table.unpack(t, 1, 24)))
end
run("keys", keys)
run("many", many, 1, 2, 3, 4, 5, 6)
-- the globals change; what changes them writes the array, or cuts it
local T
assert = function (v, m) if T[5] and v == 6 then T[5] = nil end; return v, m end
do local t = mk(24, 0.5); T = t; print("other assert", show(select(2, pcall(keys, t, 20))), show(table.unpack(t, 1, 24))) end
assert = realassert
math.sin = function (x) if x == 7 then for i = 24, 10, -1 do T[i] = nil end; T.x = 1; T.y = 2 end; return 0.5 end
do local t = mk(24, 0.5); T = t; print("other sin", show(select(2, pcall(keys, t, 20))), show(table.unpack(t, 1, 24))) end
math.sin = realsin
run("keys", keys)
