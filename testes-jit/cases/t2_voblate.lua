-- fields that an object gets after its constructor: at the places that the
-- library functions give them
local G = {}
local function order(t)
  local s = {}
  for k, v in next, t do s[#s + 1] = k .. "=" .. tostring(v) end
  return table.concat(s, " ")
end
local function make(i, kind)
  local o = {alpha = i, beta = i + 0.5}
  o.gamma = i * 2
  if kind == 1 then o.delta = "d" elseif kind == 2 then o.eps = true; o.delta = i end
  o.zeta = G
  o.eta = nil
  return o
end
local function same(i, kind)  -- by functions
  local o = {alpha = i, beta = i + 0.5}
  rawset(o, "gamma", i * 2)
  if kind == 1 then rawset(o, "delta", "d")
  elseif kind == 2 then rawset(o, "eps", true); rawset(o, "delta", i) end
  rawset(o, "zeta", G)
  return o
end
local function f(n)
  local s = 0
  for i = 1, n do
    local o = make(i, i % 3)
    G[i % 7 + 1] = o
    s = s + o.alpha * o.gamma + o.beta
  end
  return s
end
local function empty(n)
  local s = 0
  for i = 1, n do
    local o = {}
    o.x = i; o.y = i * 0.5
    if i % 50 == 0 then G[1] = o end
    s = s + o.x * o.y
    o.z = s
    if i % 60 == 0 then G[2] = o end
  end
  return s
end
local function many(n)  -- more than a template has room for
  for i = 1, n do
    local o = {}
    o.a1 = i; o.a2 = i; o.a3 = i; o.a4 = i; o.a5 = i; o.a6 = i; o.a7 = i; o.a8 = i; o.a9 = i
    o.b1 = i; o.b2 = i; o.b3 = i; o.b4 = i; o.b5 = i; o.b6 = i; o.b7 = i; o.b8 = i; o.b9 = i
    G[3] = o
  end
  return G[3].a9 + G[3].b9
end
local function list(n)  -- with items, too
  for i = 1, n do local o = {i, i + 1}; o.n = 2; o[3] = i; G[4] = o end
  return G[4].n + #G[4]
end
local function again(n, t)  -- read from where it was just stored
  local s = 0
  for i = 1, n do
    local o = {x = i}; o.y = i
    t[1] = o
    s = s + t[1].x + t[1].y
  end
  return s
end
local function three() return 3 end
local parent = {k = 5}
local function class(n)  -- a late metamethod
  local s = 0
  for i = 1, n do
    local C = {z = i}; C.__index = parent; C.__len = three
    G[8] = C
    local o = setmetatable({}, G[8])
    s = s + (o.k or 0) + #o
  end
  return s
end
for r = 1, 6 do
  print(f(60 + r))
  print(again(50, {{}}), class(50))
  for i = 1, 7 do
    local o, t = G[i], G[i]
    t = same(o.alpha, o.alpha % 3)
    if order(o):gsub("table: %S+", "T") ~= order(t):gsub("table: %S+", "T") then print("order", order(o), order(t)) end
  end
  print(empty(130), G[1].x, G[1].y, G[1].z, G[2].x, G[2].z)
  print(many(40), list(40))
end
