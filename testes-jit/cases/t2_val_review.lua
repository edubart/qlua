-- The value compiler: six wrong results found by review (the first, the assert and
-- the pairs ones with the default settings too, the others with LUA_JIT_VAL=2)
do  -- an exit made while another one is being listed (two locals that swap)
  local function f(a, b, X)
    local c
    for k, v in ipairs(X) do c = v b, a = a, b end
    return a, b, c
  end
  for i = 1, 4 do print(f(1, 2.5, {4, 5, 6})) end
end
do  -- x + 0 and x * 1 of a value whose type is only a guess
  local V
  local function src(i) local t = {V[i]} return t[1] end  -- makes a table: runs as in tier 1
  local function f(n) local y, z for i = 1, n do local x = src(i) y = x + 0 z = x * 1 end return y, z end
  V = {1, 2, 3} for i = 1, 4 do f(3) end
  V = {1, 2, "3"} local y, z = f(3) print(math.type(y), math.type(z))
  V = {1, 2, {}} print(pcall(f, 3))
end
do  -- an exit in the metamethod of a comparison with a constant
  local cnt, up = 0, 1
  local function op(i) local t = {} if i == 3 then up = 2.5 end return i end
  local P = setmetatable({}, {__le = function(p) cnt = cnt + 1 return cnt end, __add = function(p, q) cnt = cnt + 1 return cnt end, __index = function(t, k) cnt = cnt + 1 return cnt end})
  local function f(n, c) local s = 0 for i = 1, n do op(i) if c <= 1 then s = s + up end end return s end
  local function m(n, c) local s = 0 for i = 1, n do op(i) if not (c <= 1) then s = s + 100 else s = s + up end end return s end
  local function o(n, c) local s = 0 for i = 1, n do op(i) if 1 <= c then s = s + up end end return s end
  local function q(n, c) local s = 0 for i = 1, n do op(i) if c >= 1 then s = s + up end end return s end
  for i, F in ipairs{f, m, o, q} do for k = 1, 3 do cnt, up = 0, 1 print(i, F(5, P), cnt) end end
end
do  -- assert returns all its arguments
  local function g(a, b) return b or 100 end
  local function f(n, x)
    local r = 0
    for i = 1, n do r = r + g(assert(x, i)) end
    return r
  end
  print(f(50, 1))
  local function h(n, x)
    local r = 0
    for i = 1, n do r = r + select("#", assert(x, i, i)) end
    return r
  end
  print(h(50, 1))
  local function t(n, x)
    local r = 0
    for i = 1, n do local q = {assert(x, i, i)} r = r + #q end
    return r
  end
  print(t(50, 1))
end
do  -- a table that gets its array part between two loops over pairs, or before one
  -- a table with only a hash part gets an array part while an outer loop goes on
  local function f(n, at)
    local t, u = {a=1,b=2,c=3,d=4}, {}
    local s = 0
    for i = 1, n do
      for k, v in pairs(t) do s = s + v end
      if i % 2 == 0 then
        local w = i == at and t or u
        w[1] = 100
      end
    end
    return s
  end
  print(f(200, 300)) print(f(200,100)) print(f(200,150))
  local function g(t)
    local s = 0
    t[#t + 1] = 2
    for _, v in pairs(t) do s = s + v end
    return s
  end
  for _ = 1, 20 do io.write(g({a = 1, b = 3}), " ") end
  print()
end
do  -- a constant string stored in an array while all registers are in use
  local function put(t, k, v) t[k] = v return v end
  local function f1(N, t2)
    local i3, s2 = 3 
    for n = 1, N do
      s2 = (("g1")):sub(1, 60)
      for n2 = 1, 9, 2 do
        put(t2, (s2:byte(1)) % 20 + 1, 3)
        put(t2, 3, "")
      end
      i3 = (n) % 100000
      for k3, n3 in pairs(t2) do
      end
    end
  end
  print(pcall(f1, 60, {1,nil,3}))end
