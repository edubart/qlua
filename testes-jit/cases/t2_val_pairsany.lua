-- 'pairs' over keys and values of several types, over an empty or an unknown table, and
-- while the loop writes other tables; a == b, t[k] and t[k] = v with values of any type
local function keys(t) local n, s = 0, 0; for k in pairs(t) do n = n + 1; if type(k) == "string" then s = s + #k else s = s + k end end; return n, s end
local function vals(t)
  local a, b, c, last = 0, 0, 0
  for k, v in pairs(t) do
    if type(v) == "number" then a = a + v elseif type(v) == "string" then b = b + #v
    elseif type(v) == "table" then c = c + #v + (v == t.t and 1 or 0) end
    last = v
  end
  return a, b, c, last ~= nil
end
local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end
local function arr(t) local n, m = 0, 0; for i, v in pairs(t) do if v then n = n + i else m = m + 1 end; if type(v) == "number" then m = m + v end end return n, m end
local ts = {{a = 1, b = "x", t = {1, 2}}, {a = 1.5, b = 2, c = true}, {x = "abc", y = print, z = false, t = {}},
  {[1.5] = 2, a = 3, b = "y"}, {}, {a = {1}, b = {2, 3}}, {[true] = 1, [2^53] = "s", q = 1}}
local as = {{1, 2.5, "x", {}, false}, {1, 2, 3}, {"a", "b"}, {1.5, 2.5, 3}, {true, nil, 7, 8}}
local r = {0, 0, 0, 0, 0, 0}
local function add(i, x) r[i] = r[i] + x end
for i = 1, 3000 do
  local t = ts[i % (i < 1500 and 3 or 6) + 1]
  if i % 7 ~= 4 then local n, s = keys(t); add(1, n); add(2, s) end
  local a, b, c, l = vals(t); add(3, a); add(4, b + (l and 1 or 0)); add(5, c)
  local o = copy(ts[i % 7 + 1]); local n = 0
  for k, v in pairs(o) do if ts[i % 7 + 1][k] == v then n = n + 1 end end; add(6, n)
  a, b = arr(as[i % 5 + 1]); add(1, a); add(2, b)
end
print(table.unpack(r))
local function last(t) local x, y = 0; for k, v in pairs(t) do x, y = y, v; if v == 3 then break end end return x, y end
for i = 1, 300 do local x, y = last(as[i % 5 + 1]); if i > 290 then print(type(x), type(y)) end end
-- keys and values of any type that meet '__eq', '__index', '__newindex', nil and NaN
local eqs = 0
local mt = {__eq = function(a, b) eqs = eqs + 1; return a.id == b.id end}
local big = 2^53
local nan = 0/0
local long = ("ab"):rep(30)
local vs = {1, 1.0, 1.5, "1", long, ("ab"):rep(30) .. "", true, false, big, math.tointeger(big),
  math.tointeger(big) + 1, nan, {}, setmetatable({id = 1}, mt), setmetatable({id = 1}, mt),
  io.stdout, print, math.mininteger, -2^63, 0.0, -0.0, 0}
local function same(a, b, n) local c = 0; for i = 1, n do if a[i] == b[i] then c = c + i end end return c end
local other, s = {}, {}
for d = 0, #vs - 1 do
  for i = 1, #vs do other[i] = vs[(i + d - 1) % #vs + 1] end
  for j = 1, 3 do s[j] = same(vs, other, #vs) end
  print(d, s[1], s[2], s[3])
end
print(eqs, same(vs, vs, #vs))
local function get(t, ks, n) local c = 0; for i = 1, n do if t[ks[i]] then c = c + i end end return c end
local function set(t, ks, n) for i = 1, n do t[ks[i]] = i end end
local plain, seen = {}, 0
local proxy = setmetatable({[1.5] = false}, {__index = function(_, k) return k ~= true end,
  __newindex = function(t, k, v) seen = seen + v; if v % 2 == 0 then rawset(t, k, v) end end})
local ks = {}
for i = 1, #vs do ks[i] = vs[i] == vs[i] and vs[i] or "x" end
for i = 1, 20 do
  print(get(plain, ks, #ks), get(proxy, ks, #ks), get(plain, vs, #vs), seen)
  if i > 5 then set(plain, ks, #ks) end
  if i > 10 then set(proxy, ks, #ks) end
end
print(pcall(set, plain, vs, #vs), get(plain, ks, #ks))
ks[3] = nil
print(pcall(set, {}, ks, 9))

-- a variable that was a number in the inner loop, and is nil when that starts again
do
  local function found (t, u, key)
    local last = 0
    for k, v in pairs(t) do
      for a in next, u do
        if a == key then last = a end
      end
      last = nil
    end
    return last
  end
  local t, u = {}, {}
  for i = 1, 7 do t[i * 1000] = i == 6 and "a" or i end
  for i = 1, 9 do u[0.25 + i] = i % 3 == 0 end
  for turn = 1, 4 do print(turn, found(t, u, 3.25)) end
end
