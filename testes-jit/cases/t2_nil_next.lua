-- the next object of a list, or nil: what its loops read is guessed although nil was seen
local function layer(n, k)
  local t = {n = n, w = {}, d = {}}
  for i = 1, n do
    t.w[i], t.d[i] = {}, i * 0.5
    for j = 1, 8 do t.w[i][j] = (i + j) * k end
  end
  return t
end
local net = {layer(8, 0.25), layer(8, 0.5), layer(4, 1.5)}
local function back(l, nxt)
  local s = 0.0
  for o = 1, l.n do
    local e = 0.0
    if nxt then
      for i = 1, nxt.n do e = e + nxt.w[i][o] * nxt.d[i] end
    else e = l.d[o] end
    s = s + e
  end
  return s
end
local s = 0.0
for step = 1, 3000 do
  for l = #net, 1, -1 do s = s + back(net[l], net[l + 1]) end
end
print(s)
-- and other things than such objects
net[3] = nil net[4] = false
for step = 1, 3000 do
  for l = 2, 1, -1 do s = s + back(net[l], net[l + 1]) end
  if step == 1500 then net[2].d[3] = 7 net[2].w[1] = setmetatable({}, {__index = function(_, k) return k end}) end
end
print(s, pcall(back, net[1], 5))
