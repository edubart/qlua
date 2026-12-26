-- The value compiler guesses types: of items unlike the first one ("vusual"), of fields
-- of unknown tables ("vnametypes")
local function sum(t, from, to) local s = 0 for i = from, to do local x = t[i] if x then s = s + x end end return s, math.type(s) end
local a = {false} for i = 2, 200 do a[i] = i / 2 end a[150] = false a[160] = 7
print(sum(a, 2, 100)) print(sum(a, 1, 200)) print(sum(a, 100, 300))
local function walk(n) local fifo, size, i, s = {{1, {2}, {3, {4}}}, 0, 0, 0}, 1, 1, 0
  while i <= size do local e = fifo[i] s = s + e[1]
    if e[2] then size = size + 1 fifo[size] = e[2] end if e[3] then size = size + 1 fifo[size] = e[3] end i = i + 1 end
  return s, size end
local s = 0 for i = 1, 200 do local x, y = walk(i) s = s + x + y end print(s)
local A, B = {}, {} A.__index = A B.__index = B
function A:f(x) return x + self.v end function B:f(x) return x * self.v end
local os = {setmetatable({v = 1}, A)} for i = 2, 50 do os[i] = setmetatable({w = 1, v = i % 9 == 0 and 1.5 or 1}, B) end
local function all(n) local s = 0 for k = 1, n do for i = 1, #os do s = os[i]:f(s) end end return s end
print(all(40), all(3))
local function near(ps, q, n) local c = 0 for i = 1, n do local p = ps[i % #ps + 1] local a, b = p[1], p[2]
  c = c + (a.x - q.x) * (b.y - q.y) - (b.x - q.x) * (a.y - q.y) end return c, math.type(c) end
local ps = {} for i = 1, 20 do ps[i] = {{x = i, y = 2 * i}, i % 2 == 0 and {y = 3, x = i} or {x = 1, y = 1, z = 0}} end
print(near(ps, {x = 1, y = 2}, 300)) ps[7][1].x = 0.5 print(near(ps, {x = 1, y = 2}, 300)) print(near(ps, {y = 2.5, x = 1}, 300))
-- compiled while the argument is nil: a guess by name must not hide the better version
local function back(me, nxt) local s = 0
  for o = 1, me.n do local e = 0 if nxt then for n = 1, nxt.n do e = e + nxt.w[n][o] * nxt.d[n] end else e = me.d[o] end
    s = s + e * me.w[o][1] end return s, math.type(s) end
local function layer(n, m, x) local l = {n = n, w = {}, d = {}} for i = 1, n do l.w[i] = {} l.d[i] = i * x for j = 1, m do l.w[i][j] = i + j * x end end return l end
local net, t = {layer(4, 4, 1), layer(4, 4, 0.5), layer(4, 4, 2)}, 0
for k = 1, 200 do for i = #net, 1, -1 do t = t + back(net[i], net[i + 1]) end end print(t, back(net[1], net[2]))
