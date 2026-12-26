-- Temporary objects of the value compiler: what their exits, late keys and
-- metatables did wrong (found by review)
do  -- a key that is not in the template, before one that is, in an exit
  local G = {}
  local function f (n, k)
    local s = 0
    for i = 1, n do
      local r = {x = i}
      if i == k then r.b = i + 1000; r.a = i + 2000; return r, s end
      r.a = i + 0.5
      s = s + r.a + r.x
    end
    return nil, s
  end
  for t = 1, 40 do f(60, 0) end
  for t = 1, 40 do G[#G + 1] = f(60, t) end
  for i, r in ipairs(G) do local n = 0; for k in pairs(r) do n = n + 1 end
    print(i, r.x, r.a, r.b, n) end
end
do  -- an object inside of two objects that change places
  local function f (n, k)
    local x, y = {v = 1}, {v = 2}
    local a, c = {o = x}, {o = y}
    local s = 0
    for i = 1, n do
      if a.o == x then s = s + 1 end
      a.o.v = a.o.v + 1
      a, c = c, a
      if i == k then break end
    end
    return s, x.v, y.v, a.o == x, a.o == y, c.o == x, c.o == y
  end
  for t = 1, 30 do print(f(10, t)) end
  for t = 1, 100 do f(10, t % 12) end
  print(f(9, 20))
end
do  -- a late key of the object that the next turn replaces (threshold 64)
  local function f (n, k)
    local a, b = {x = 1}, {x = 2}
    local s = 0
    for i = 1, n do
      a.late = 7
      b, a = a, b
      b = {x = i}
      a = {x = b.x + 1}
      if i == k then a.late = 9 return s, a, b end
      s = s + a.x
    end
    return s, a, b
  end
  for t = 1, 100 do local s, a, b = f(5, t % 7 + 1) print(s, a.x, a.late, b.x, b.late) end
end
do  -- metatables made in a loop, whose __gc and __mode count (not for each hash seed)
  local cls = {c = 7}
  local n, w = 0, 0
  local fin = function (o) n = n + 1 end
  local function f (it) for i = it, it + 9 do setmetatable({id = i}, {__index = cls, __gc = fin}) end end
  local function g () for i = 1, 20 do local t = setmetatable({{}}, {__mode = "v", __name = "x"}) if i == 20 then return t end end end
  for it = 1, 1000 do f(it) end
  for it = 1, 1000 do local t = g() if it % 100 == 0 then collectgarbage() w = w + #t end end
  collectgarbage() print(n, w)
end
do  -- a collection when a loop over ipairs makes its objects again
  collectgarbage("param", "pause", 20)
  local B = {1.5, 2.5, 3.5, 4.5, 5.5}
  local function f (B)
    local s, t = 0, 0
    local a = {x = 0.5}
    local b = a
    for i, v in ipairs(B) do
      s = s + v
      t = t + i
      b.x = b.x + a.x
      a = {x = v}
      b = a
    end
    return s, a.x, b.x, a == b, t
  end
  local function g (B)
    local s, t = 0, 0
    local a = {x = 0.5}
    local b = a
    for i, v in ipairs(B) do
      s = s + v
      t = t + i
      if v > 3 then b = {x = v} a = b end
      a.x = a.x + 1
    end
    return s, a.x, b.x, a == b, t
  end
  local c = {}
  for _, h in ipairs{f, g} do
  for n = 1, 3000 do
    local s, x, y, e, t = h(B)
    local k = s .. " " .. x .. " " .. y .. " " .. tostring(e) .. " " .. t
    c[k] = (c[k] or 0) + 1
  end end
  local o = {} for k, v in pairs(c) do o[#o + 1] = k .. " " .. v end table.sort(o)
print(table.concat(o, "\n"))
  collectgarbage("param", "pause", 200)
end
