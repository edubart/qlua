-- Inlined functions whose upvalues are locals of the function that has the loop:
-- the region uses the slots ('upslots', tr_chkup).  Mutation point t2.call.up

-- read and written, by the functions and by the loop itself; types change
do
  local n, f, s, t = 0, 0.5, "x", {k = 1, l = 2.5}
  local function add (d) n = n + d end
  local function get () return n end
  local function fl () f = f * 1.5 % 7; return f end
  local function fld (d) t.k = t.k + d; t.l = t.l + t.k; return t.l end
  local function const () t.c = 5; t.d = nil; t.e = "s"; return t.c end
  local x = 0
  for i = 1, 300 do
    add(i); n = n + 1; add(1); x = x + get() + const()
    if i % 50 == 0 then n = n + 0.25 end
    x = x + fl() + fld(i % 3)
    if i == 200 then t = {k = 0.5, l = 1, z = 0} end
  end
  print("local", n, x, f, t.k, t.l, t.c, t.d, t.e)
  for i = 1, 200 do add("1"); if i == 100 then n = "5" end end
  print("local", n, math.type(n))
  for i = 1, 200 do if i == 150 then n = 7 end; add(1.5) end
  print("local", n)
end

-- one uses the other, three deep; one calls itself
do
  local calls, depth = 0, 0
  local function a (x) calls = calls + 1; return x * 2 end
  local function b (x) calls = calls + 10; return a(x) + 1 end
  local function c (x) calls = calls + 100; return b(x) + b(x + 1) end
  local function r (x) if x == 0 then return 0 end; depth = depth + 1; return r(x - 1) + 1 end
  local s = 0
  for i = 1, 300 do s = s + c(i) + r(i % 4) end
  print("nested", s, calls, depth)
  for i = 1, 300 do  -- another function meanwhile
    if i == 150 then a = function (x) calls = calls - 1; return -x end end
    s = s + c(i)
  end
  print("nested", s, calls)
  for i = 1, 200 do s = s + c(i); if i == 100 then b = math.abs end end
  print("nested", s, calls)
end

-- classes that are locals
do
  local A = {}; A.__index = A
  local count = 0
  function A.new (x) return setmetatable({x = x}, A) end
  function A:get () return self.x end
  function A:upd (k) count = count + 1; self.x = self.x + k end
  local B = setmetatable({}, {__index = A}); B.__index = B
  function B.new (x) return setmetatable(A.new(x), B) end
  function B:upd (k) A.upd(self, k * 2) end
  local o, p, s = B.new(1), A.new(1), 0
  for i = 1, 400 do
    o:upd(1); p:upd(i); s = s + o:get() + p:get() % 7
    if i == 300 then function A:upd (k) self.x = self.x - k end end
  end
  print("class", s, count, o.x, p.x)
  for i = 1, 200 do local q = B.new(i); q:upd(i); s = s + q:get() end
  print("class", s, count)
end

-- the closure at a call has its upvalue somewhere else than the one before:
-- in the same slot after it was closed, in another slot, on the heap
do
  local fs = {}
  local function site (g, k) local s = 0; for i = 1, k do s = s + g(i) end; return s end
  local out = {}
  for round = 1, 6 do
    local v = round * 100
    local function g (d) v = v + d; return v end
    fs[round] = g
    for i = 1, 60 do out[#out + 1] = g(i) end
    v = v + 0.5
    for i = 1, 60 do out[#out + 1] = fs[round // 2 + 1](i) end  -- (an old one)
  end
  local s = 0
  for i = 1, #out do s = s + out[i] * (i % 5) end
  print("closed", #out, s, site(fs[1], 100), site(fs[2], 100))

  local function two (sel, k)
    local a, b, c = 1, 1000, 1000000
    local function mk () return function (d) c = c + d; return c end end
    local fa, fb = function (d) a = a + d; return a end, nil
    fb = function (d) b = b + d; return b end
    local g, s = nil, 0
    for i = 1, k do
      if sel == 1 then g = fa elseif sel == 2 then g = fb
      else g = (i % 2 == 0) and fa or fb end
      s = s + g(1)
    end
    g = mk()
    for i = 1, k do s = s + g(1) end
    return s, a, b, c
  end
  for sel = 1, 3 do print("two", two(sel, 200)) end
end

-- the same Proto, its variable in two slots by turns: the closure comes through
-- a table, so that no code that the region left out runs
do
  local function run (k, turn)
    local p, q, s, gs = 1, 1000, 0, {}
    local function up (first)
      if first then return function () return p end end
      return function () return q end
    end
    gs[1] = up(true); gs[2] = up(false)
    for i = 1, k do
      local g = gs[turn and i % 2 + 1 or 1]
      s = s + g(); p = p + 1; q = q + 3
    end
    return s, p, q
  end
  for _ = 1, 4 do print("turns", run(100, false)) end
  for _ = 1, 4 do print("turns", run(100, true)) end
end

-- 'debug' gives a closure another variable, or sets the variable, in the loop
do
  local v, w, s = 1, 1000, 0
  local function g () return v end
  local function h () return w end
  local function none () end
  local act = none
  for i = 1, 600 do
    s = s + g() * 2 + h()
    act(i)
    if i == 200 then act = function (i) if i == 250 then debug.upvaluejoin(g, 1, h, 1) end end
    elseif i == 300 then act = function (i) if i == 350 then debug.setupvalue(g, 1, 7.5) end end
    elseif i == 400 then act = function (i) if i == 450 then
        local k = 1
        while true do
          local n = debug.getlocal(2, k)
          if n == "v" then debug.setlocal(2, k, 11); break end
          if n == nil then break end
          k = k + 1
        end
      end end
    end
    v = v + 1
  end
  print("debug", s, v, w)
end

-- in coroutines, whose stacks grow; the variable of another coroutine's frame
do
  local function body (k, ext)
    local a, s = 0, 0
    local function inc () a = a + 1; return a end
    local function deep (n) if n > 0 then return 1 + deep(n - 1) end; return inc() end
    for i = 1, k do
      s = s + inc()
      if i % 90 == 0 then s = s + deep(300) end
      if i % 100 == 0 then coroutine.yield(s) end
      if ext then s = s + ext() end
    end
    return s, a, inc
  end
  local out, inc0 = {}, nil
  for r = 1, 4 do
    local ext = nil
    if r > 2 then local e = 0; ext = function () e = e + 2; return e end end
    local co = coroutine.wrap(body)
    local x, y, z = co(400, ext)
    while y == nil do out[#out + 1] = x; x, y, z = co() end
    out[#out + 1] = x; out[#out + 1] = y; out[#out + 1] = z()
  end
  print("coroutine", table.concat(out, " "))
end

-- errors: the names and lines, and the variables after them
do
  local n, t = 0, {x = 1}
  local function f (i) n = n + 1; t.x = t.x + i; return t.x end
  local function loop (k)
    local m, u = 0, {y = 0}
    local function g (i) m = m + 1; u.y = u.y + i; return u.y end
    for i = 1, k do
      if i == 150 then u = nil end
      g(i)
    end
  end
  print("error", pcall(loop, 100)); print("error", pcall(loop, 200))
  print("error", pcall(loop, 200))
  local ok, e = pcall(function ()
    for i = 1, 300 do f(i); if i == 250 then t = 5 end end
  end)
  print("error", ok, e, n)
end

-- seen by a hook and by 'debug.getlocal' while they are in registers
do
  local sum, seen = 0, 0
  local function add (x) sum = sum + x; return sum end
  local function look ()
    for k = 1, 50 do
      local name, v = debug.getlocal(2, k)
      if name == "sum" then return v end
    end
  end
  for i = 1, 300 do
    add(i)
    if i % 40 == 0 then seen = seen + look() end
  end
  print("getlocal", sum, seen)
end

-- '_ENV' as a local; more upvalues than are followed
do
  local r
  do
    local print, _ENV = print, {k = 1, m = {f = function (x) return x + 1 end}}
    local function f (x) k = k + m.f(x); return k end
    local s = 0
    for i = 1, 200 do s = s + f(i) end
    print("env", s, k)
  end
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  local function many () a = b + c; b = d + e; h = f + g; return a + b + h end
  local s = 0
  for i = 1, 200 do s = s + many(); d = d + 1; g = g - 1 end
  print("many", s, a, b, h)
end

-- tail calls, several results, swaps through upvalues
do
  local x, y = 1, 2
  local function swap () x, y = y, x; return x, y end
  local function t1 (a) x = x + a; return swap() end
  local s = 0
  for i = 1, 300 do
    local p, q = t1(i % 3)
    s = s + p * 2 + q; x = x % 1000; y = y % 777
  end
  print("tail", s, x, y)
end

-- compiled for a closure whose table is on the heap; then that of another one is
-- a variable of the loop, whose slot is out of date (t2.upv.frameglob)
do
  local function run (k, heap)
    local T, U, s = {x = 1, y = 2}, {x = 100, y = 200}, 0
    local function g () return T.x end
    if heap then heap[1] = g end
    local h = heap and heap[2] or g
    for i = 1, k do
      T, U = U, T
      s = s + h() + T.y
    end
    return s
  end
  local keep = {}
  run(1, keep); keep[2] = keep[1]
  for _ = 1, 4 do print("glob", run(300, keep)) end
  for _ = 1, 4 do print("glob", run(301)) end
  for _ = 1, 4 do print("glob", run(300, keep), run(301)) end
end

-- an inlined function whose store to a global calls '__newindex', which gives
-- the function another variable before its next use (t2.call.upbridge)
do
  local join, print, setmetatable = debug.upvaluejoin, print, setmetatable
  local hook
  local _ENV = setmetatable({}, {__newindex = function (_, _, i) hook(i) end})
  local function run (n, at)
    local a, b, f = 1, 1000, nil
    local function g () return b end
    function f (i) a = a + 1; X = i; a = a + 2; return a end
    local s = 0
    hook = function (i) if i == at then join(f, 1, g, 1) end end
    for i = 1, n do s = s + f(i) end
    return s, a, b
  end
  for _ = 1, 3 do print("newindex", run(300, 0)) end
  for _ = 1, 3 do print("newindex", run(300, 200)) end
end

-- the variable has a table that is not created ('ljit_r_virt.h')
do
  local out, last = {}, nil
  local function run (k, at)
    local v, w, s = {x = 0, y = 0}, nil, 0
    local function add (d) v.x = v.x + d; return v.y end
    local function set (a, b) v = {x = a, y = b} end
    local function get () return v end
    local function none () return w end
    local function far (i) if i % 100 == 0 then out[#out + 1] = v.x + v.y; last = v end end
    for i = 1, k do
      v = {x = i, y = i + 0.5}
      s = s + add(2) + v.x
      set(i, v.x); s = s + add(1) + get().x
      w = {x = s, y = i}
      if none().x ~= s then print("bad", i) end
      if i % 50 == 0 then far(i) end
      if i == at then return v, w, s, none end
      set(v.y, v.x)
    end
    return v, w, s, get
  end
  for _, at in ipairs{0, 100, 201, 0, 299, 300} do
    local v, w, s, f = run(300, at)
    print("virtual", v.x, v.y, w.x, w.y, s, f() == v, f() == w, last.x)
  end
  print("virtual", #out, out[1], out[#out])
end

-- in such a function a virtual table gets real ('#q'): what is known of the
-- functions stays (check build: "upvalues forgotten")
do
  local function run (n)
    local x, y, q, t = 1, 2, {1, 2, 3}, {x = 1}
    local function fa (p)
      q[#q + 1] = x
      if #q > 9 then q = {1, 2} end
      q = {p, 2, 3, x}
      return t.x
    end
    for i = 1, n do local o = x; x = (x + fa(i) * i) % 400; y = (y + q[4] - o) % 100 end
    return #q, q[1], q[4], x, y
  end
  for k = 1, 12 do print("real", run(20 + k)) end
end
