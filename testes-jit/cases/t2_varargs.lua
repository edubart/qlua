-- tier 2: inlined functions with '...'.  Their frame is after the extra
-- arguments, whose number is known at the call; OP_VARARG copies them.  Exits
-- in the middle of them make the frame that OP_VARARGPREP makes, with the
-- extra arguments below it

ZERO = 0  -- (code whose globals were never read is left out: these exits)
local function show (name, ...)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = math.type(t[i]) == "float" and ("%.14g"):format(t[i]) or tostring(t[i])
  end
  print(name, table.concat(t, " "))
end

-- 1. all ways to use '...'
do
  local function add (a, b, c) return (a or 0) + (b or 0) * 2 + (c or 0) * 3 end
  local function pass (f, ...) return f(...) end              -- tail call
  local function pass1 (f, ...) local r = f(...); return r end
  local function both (f, ...) return f(...) + f(..., 1) end  -- one value of it
  local function first (...) return (...) end
  local function three (...) local a, b, c = ...; return a, c, b end
  local function all (...) return ... end
  local function some (a, ...) return a, ... end
  local function swap (a, b, ...) return b, a, ... end
  local function none (...) return end
  local function max (...) return math.max(...) end
  local function run (n)
    local s, t, u = 0, 0.5, 0
    for i = 1, n do
      s = s + pass(add, i, 2) + pass1(add, i) + both(add, i, 1, 1)
      s = s + pass(add) + pass(pass, add, i, i, i) + pass1(pass, pass1, add, 1, i)
      local a, b, c = three(i, t)
      if c ~= t or b ~= nil or a ~= i then return "three", a, b, c end
      a, b, c = three(i, t, s, u)
      if c ~= t or b ~= s then return "three", a, b, c end
      a, b, c = all(i, s)
      if a ~= i or b ~= s or c ~= nil then return "all", a, b, c end
      a, b, c = all(i, s, t, u)
      if a ~= i or b ~= s or c ~= t then return "all", a, b, c end
      a, b = some(i); if a ~= i or b ~= nil then return "some", a, b end
      a, b, c = swap(i, s, t)
      if a ~= s or b ~= i or c ~= t then return "swap", a, b, c end
      a = none(i, s); if a ~= nil then return "none", a end
      u = u + first(t, i) + max(i, 7) + pass(all, t, 2)
      t = first(t) + 0.25
      s = s % 100003
    end
    return s, t, u
  end
  for k = 1, 5 do show("uses", run(k * 40)) end
end

-- 2. exits in such a function: the interpreter goes on in its frame
do
  local out, cut = {}, 0
  local function late (k, ...)
    local a, b = ...
    if a % 50 == 0 then             -- not compiled at first
      local n, t = select("#", ...), {...}
      out[#out + 1] = n * 1000 + #t * 100 + k + t[2]
      a, b = select(2, ...)
      return a + b + (select(-1, ...)), ...
    end
    return a + b + ZERO, ...
  end
  local function outer (...) local r, x, y, z = late(3, ...); return r + z, x + y end
  local function tail (...) return outer(...) end
  local function run (n)
    local s, t = 0, 0
    for i = 1, n do
      local a, b = outer(i, 2, 3)
      s = s + a; t = t + b
      a, b = tail(i + 1, 5, 0.5)
      s = s + a; t = t + b
    end
    return s, t
  end
  show("exits", run(120)); show("exits", run(230)); show("exits", #out, table.unpack(out))
  -- types that change
  local function sum (x, ...) local y, z = ...; return x + y * z, ... end
  local function run2 (v, n)
    local s, l = 0, 0
    for i = 1, n do local r, a, b = sum(i, v, 2); s = s + r; l = a end
    return s, l
  end
  local mt = setmetatable({}, {__mul = function (a, b) return b * 10 end})
  -- the function that gets them changes
  local function pass (f, ...) return f(...) end
  local function sum1 (x, ...) local y, z = ...; return x + y * z end
  local function other (a, b, ...) local c, d = ...; return a * 2 + b + c * d end
  local function run3 (n, at)
    local s, h = 0, {f = sum1}
    for i = 1, n do
      if i == at then h.f = other elseif i == at + 3 then h.f = math.max end
      s = s + pass(h.f, i, 1, i + 0.5, i)
    end
    return s
  end
  for k = 1, 4 do show("other", run3(100, k * 20)) end
  show("types", run2(1, 100)); show("types", run2(1.5, 100))
  show("types", (run2(mt, 100))); show("types", run2("3", 100)); show("types", run2(2, 100))
end

-- 3. what the debug library sees there: parameters, extra arguments, and
-- the nil in the place of the vararg table
do
  local seen
  function LOOK (where)
    local t = {where}
    for l = 2, 4 do
      local info = debug.getinfo(l, "utl")
      t[#t + 1] = ("%s/%s/%d/%s/%d:"):format(info.nparams, info.isvararg, info.nups,
                                         info.istailcall, info.currentline)
      for _, d in ipairs{1, -1} do
        for i = d, d * 9, d do
          local n, v = debug.getlocal(l, i)
          if n == nil then break end
          if type(v) == "table" and rawget(v, "x") then v = "x" .. v.x end
          if n ~= "(temporary)" and n ~= "(C temporary)" and type(v) ~= "function" and
             type(v) ~= "table" then t[#t + 1] = n .. "=" .. tostring(v) end
        end
      end
    end
    seen = table.concat(t, " ")
  end
  local function f (a, ...)
    local x, y = ...
    if x > 90 then LOOK("f"); y = y + 1 end
    return a + x + ZERO, y
  end
  local function g (...) local p, q = f(1, ...); return p + q end
  local function h (f, ...) return f(...) end
  local function fill (n, ...)  -- (real calls: other values in all slots)
    if n > 0 then return fill(n - 1, n, 1, 2, 3, 4, 5, 6, 7, 8) end
    return 1
  end
  local function run (n)
    local s = 0
    for i = 1, n do
      s = s + fill(2); s = s + g(i, 7, "x"); s = s + h(f, i, i, 8, nil)
    end
    return s
  end
  for _, n in ipairs{80, 91, 92} do show("debug", n, run(n)); print(seen) end
  -- the same with a table that is not created in the loop
  local P = {}; P.__index = P
  local function g2 (...)
    local x = ...
    if x % 97 == 0 then LOOK("g2") end
    return x + ZERO
  end
  local function run2 (n)
    local s = 0
    for i = 1, n do
      local p = setmetatable({x = i, y = i + 1}, P)
      s = s + g2(p.x, i + 2, p, s) + p.y
    end
    return s
  end
  for n = 96, 98 do show("debug", n, run2(n)); print(seen) end
  -- errors
  local function e (a, ...) local x = ...; return a + x end
  local function bad (n, v) local s = 0
    for i = 1, n do s = s + h(e, i, i < n and 1 or v) end
    return s end
  print(pcall(bad, 100, 1)); print(pcall(bad, 100, {})); print(pcall(bad, 100))
  print(xpcall(bad, function (m) return (debug.traceback(m):gsub("%[C%].*", "")) end, 90, "x"))
end

-- 4. more arguments than the frame has slots; recursion; a yield; collections
do
  local function many (...) local s = 0
    local a, b, c, d, e, f, g, h, i, j, k, l = ...
    return a + b + c + d + e + f + g + h + i + j + k + (l or 0) end
  local function to (f, ...) return f(...) end
  local function co (...) if (...) % 40 == 0 then coroutine.yield(...) end return ... end
  local function gc (...) if (...) % 60 == 0 then collectgarbage() end return ... end
  local function run (n)
    local s = 0
    for i = 1, n do
      s = s + to(many, i, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, i)
      s = s + to(to, to, many, i, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11.5)
      local a, b, c = co(i, {i}, "k" .. i)
      local d, e, f = gc(a, b, c)
      if e[1] ~= i or f ~= "k" .. i or d ~= i then return "bad", i end
    end
    return s
  end
  local c = coroutine.wrap(run)
  local r = {c(170)}
  while type(r[2]) == "table" do io.write(r[1], " ", r[2][1], " ", r[3], ";"); r = {c()} end
  print(); show("many", r[1])
  local function deep (n, ...) if n == 0 then return ... end return deep(n - 1, n, ...) end
  -- near the end of the stack, which grows in a call from such a function: what
  -- is above the end is lost then.  (New functions each time: the exit is
  -- taken once)
  function DEEP (n) if n > 0 then return 1 + DEEP(n - 1) end return 0 end
  local code = [[
    local function sum (a, b, ...) local c = ...; return a + b + c end
    local function last (...) DEEP(40); local n = select("#", ...); return (select(n, ...)) end
    local function wide (h, ...) return h.f(...) end
    local function loop (n)
      local s, h = 0, {f = sum}
      for i = 1, n do
        if i == 15 then h.f = last end
        s = s + wide(h, i, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
          16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, i)
      end
      return s
    end
    local function at (d, n)
      if d > 0 then local r = at(d - 1, n); return r end
      return loop(n)
    end
    return at]]
  local s = 0
  for d = 0, 70 do
    local at = load(code)()
    for _ = 1, 9 do s = s + at(0, 14) end
    s = s + coroutine.wrap(at)(d, 20)
  end
  show("wide", s)
  s = 0
  for i = 1, 100 do local a, b, c = deep(3, i, 5); s = s * 3 % 1000003 + a + b * 2 + c * 3 end
  show("deep", s)
end

-- a function with a vararg table, and exits with virtual tables around
do
  local function tab (a, ...t) return a + t[1] + t.n end
  local function len (a, ...t) return a + #t end
  local function name (x, ...) local y = ...; if x % 70 == 0 then y = y + select(2, ...) + #{...} end return y + ZERO end
  local P = {}; P.__index = P
  function P.sum (p, ...) return p.x * p.y + name(p.x, ...) end
  local s = 0
  for i = 1, 300 do
    local p = setmetatable({x = i, y = 2}, P)
    s = s + tab(i, 1, 2) + p:sum(i, 3) + name(i, i, p.x)
  end
  show("table", s)
  s = 0
  for i = 1, 300 do s = s + len(i, i, 3) end
  show("table", s)
end

-- the parameters are erased where the call put them: they keep no object alive
do
  local weak, items = setmetatable({}, {__mode = "v"}), {}
  function CLEAR () items[90] = nil; collectgarbage() end
  local function drop (o, ...)
    local x = ...
    o = nil
    if x == 90 then CLEAR(); print("weak", weak[1] == nil, ...) end
    return x + ZERO
  end
  local function run (n) local s = 0
    for i = 1, n do s = s + drop(items[i], i, 2) end
    return s end
  for i = 1, 100 do items[i] = {} end
  weak[1] = items[90]
  show("weak", run(100))
end

-- a chunk: it has no local for the vararg table
do
  local f = load("local o, a = ...; local r = o.x; return r + a + o.y + ZERO")
  local deep = {}
  local o = setmetatable({}, {__index = function (t, k) deep[1] = k; return tonumber('7') end})
  local function run (n) local s = 0
    for i = 1, n do s = s + f(o, i) end
    return s end
  show("chunk", run(100), run(200), deep[1])
end

-- 5. event handlers and a class library
do
  local log = {n = 0}
  local function on (h, ...) log.n = log.n + 1; return h.f(h, ...) end
  local h = {sum = 0, f = function (self, a, b) self.sum = self.sum + a; return b end}
  local function class ()
    local c = {}; c.__index = c
    c.new = function (...) local o = setmetatable({id = 1}, c); o:init(...); return o end
    return c
  end
  local P = class()
  function P:init (x, y) self.x = x; self.y = y end
  local s, last = 0, nil
  for i = 1, 300 do
    s = s + on(h, i, 2)
    local p = P.new(i, i + 1); s = s + p.x * p.y
    if i % 100 == 0 then last = p end
  end
  show("events", s, log.n, h.sum, last.x, last.y, last.id, getmetatable(last) == P)
end

-- 6. metamethods with '...', of an object in the first register
do
  local class = {sum = function (o, i) return i end, z = 5}
  local function id (v) return v end
  local mt = {__index = function (o, k, ...) return id(class[k]) end}
  local function f1 (o, n) local s = 0 for i = 1, n do s = s + o:sum(i) end return s end
  local function f2 (o, n) local s = 0 for i = 1, n do s = s + o.z end return s end
  local r1, r2
  for i = 1, 60 do
    local o = setmetatable({}, mt)
    r1, r2 = f1(o, 40), f2(o, 40)
  end
  show("metamethods", r1, r2)
end

-- 7. callbacks with '...' made at the call
do
  local function each (f, n) local s = 0 for k = 1, n do s = s + f(k, k + 1, k * 2) end return s end
  local function call (f, ...) return f(...) end
  local function loop (n)
    local sum, last = 0, nil
    for i = 1, n do
      local d = i % 3
      sum = sum + call(function (...) local a, b = ...; return a + (b or 0) + d end, i, 2)
      sum = sum + call(function (a, ...) last = select('#', ...); sum = sum + 1; return a end, i, 2, 3)
      sum = sum + each(function (x, ...) local y, z = ...; return x * y - z + d end, 3)
      call(function (...) local t = {...}; d = d + #t end, i, i)
      sum = sum + d
    end
    return sum, last
  end
  for r = 1, 5 do show("callback", loop(100)) end
  local function caps (n) local fs = {}
    for i = 1, n do fs[i % 4 + 1] = call(function (...) local p = ...; return function () p = p + i; return p end end, i) end
    return fs[1]() + fs[2]() + fs[3]() + fs[4](), fs[1]() end
  for r = 1, 5 do show("callback", caps(200)) end
end

-- 8. an argument whose type is known on one way only: its check fails at the
-- first instruction of the inlined function (t2.varg.exit)
do
  local C = {}; C.__index = C
  local function f (a, b) return b end
  C.n = function (...) return f(...) end
  C.m = function (self, ...) return (select('#', ...)) end
  local function va (...) local a = ...; return a end
  local function vb (x, ...) local a, b = ...; return a + x end
  local o = setmetatable({f = 1, g = 2}, C)
  local function r1 (n, a) local s = 0 for i = 1, n do s = s + o:n((-1 < a and -1 or a)) end return s end
  local function r2 (n, a) local s = 0 for i = 1, n do s = s + va((i < a and i or a)) end return s end
  local function r3 (n, a) local s = 0 for i = 1, n do s = s + vb(1, (i < a and i or a), 2) end return s end
  local function r4 (n, a) local s, k = 0, 1 for i = 1, n do k = o:n((-1 < a and -1 or a)); s = s + o:m(k, a) + (k == a and 1 or 2) end return s end
  local vals = {1, 2.5, -7, -3.5, "20", 3}
  for j = 1, 24 do local v = vals[j % #vals + 1]
    for q, r in ipairs{r1, r2, r3, r4} do show("argument", j, q, pcall(r, 40, v)) end
  end
end
