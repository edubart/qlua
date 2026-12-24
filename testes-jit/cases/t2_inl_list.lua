-- tier 2: loops over a list of handlers ('l[i](...)'): all of the array are
-- inlined at the call, up to 8 of them, also those that set locals of the running
-- function and those with more parameters than the call has arguments.  An
-- event without handlers that comes later, handlers that are replaced, and
-- closures of the same Protos whose locals are others ('t2.call.ups').
local Emitter = {} Emitter.__index = Emitter
function Emitter.new() return setmetatable({h = {}}, Emitter) end
function Emitter:on(ev, f)
  local l = self.h[ev]
  if not l then l = {}; self.h[ev] = l end
  l[#l + 1] = f
  return self
end
function Emitter:emit(ev, ...)
  local l = self.h[ev]
  if l then for i = 1, #l do l[i](...) end end
end

local function run(n, old, swap)
  local e, sum, cnt, last = Emitter.new(), 0, 0, nil
  local f = function(x) sum = sum + x end
  local g = function(x, y, z) cnt = cnt + (y or 1) + (z == nil and 0 or 100) end
  local h = function(s) last = s end
  e:on("add", f):on("add", g):on("name", h)
  for i = 1, n do
    e:emit("add", i % 10, 2)
    e:emit("add", 1)
    if i % 4 == 0 then e:emit("name", i) end
    if i % 7 == 0 then e:emit("none") end
    if i == n // 2 then
      if old then e.h.add[1], e.h.add[2] = old[1], old[2] end
      if swap then pcall(swap, f, 1, function() return cnt end, 1) end
    end
  end
  return sum, cnt, last, {f, g}
end
local a, b, c, fs = run(400)
print(a, b, c)
fs[1](5) fs[2](5)  -- (their locals are closed)
print(select(2, run(400, fs)), (run(400, fs)))
print(run(400, nil, debug.upvaluejoin) == run(400, fs))
print(select("#", run(401)), (run(401)))

-- lists of different lengths, the last one too long
local function fire(l, n)
  local s = 0
  for r = 1, n do for i = 1, #l do s = s + (l[i](r, i) or 0) end end
  return s
end
local acc = {0, 0, 0}
local H = {function(x) return x end, function(x, y) return y end,
  function(x, y, z) return z end, function(x) acc[1] = acc[1] + x end,
  function(x, y) acc[2] = x * y end, function() acc[3] = acc[3] + 1 end,
  function(x) if x > 5 then return 0.5 end end, function(x) return -x end,
  function(x) return x % 3 end, function(x, y) return x // y end}
for _, k in ipairs {1, 2, 3, 5, 8, 9, 10} do
  local l = table.move(H, 1, k, 1, {})
  print(k, fire(l, 60), acc[1], acc[2], acc[3])
  l[1] = H[10]
  print(k, fire(l, 60))
end
local e = {H[1], H[2]}
print(fire(e, 100), fire({e[2], print and H[8], 7 and H[4]}, 50))

-- a call in an inlined function that never runs at first, then does
local function maybe(t, f, x) if t[x] then return f[t[x]](x) end return x end
local function rare(n, at)
  local s, t, f = 0, {}, {}
  for i = 1, n do
    s = s + maybe(t, f, i % 5)
    if i == at then t[2] = "k"; f.k = H[8] end
  end
  return s
end
print(rare(300, 1000), rare(300, 100), rare(300, 1))
-- always the same one of the array, by a constant
local function first(n) local s = 0 for i = 1, n do s = s + H[1](i) - H[3](i, 2, 1) end return s end
print(first(200))
