-- Calls of tables with a '__call' function, inlined in regions: the function
-- gets the table and then the arguments (t2.cm.arg), all checks come before
-- slots change, and the frame that an exit makes counts the extra argument
-- (t2.cm.status: debug.getinfo's 'extraargs')
local function each (name, f, ...)
  local r = {}
  for i = 1, 3 do r[i] = table.concat({tostring(select(2, pcall(f, 80, ...)))}, " ") end
  print(name, table.concat(r, " "))
end
local info
function look () info = debug.getinfo(2, "tf") end
local P = {} P.__index = P
setmetatable(P, {__call = function (c, x, y) return setmetatable({x = x, y = y or 7}, c) end})
function P:add (o) return P(self.x + o.x, self.y + o.y) end
function P:sum () return self.x + self.y end
P.__add = function (a, b) return P(a.x + b.x, a.y + b.y) end
each("new", function (n) local s = 0 for i = 1, n do local p = P(i, 2) s = s * 3 % 10007 + p.x + p.y end return s end)
each("one", function (n) local s = 0 for i = 1, n do s = s * 3 % 10007 + P(i):sum() end return s end)
each("more", function (n) local s = 0 for i = 1, n do s = s * 3 % 10007 + P(i, 3, s, 5):sum() end return s end)
each("none", function (n) local s = 0 for i = 1, n do s = s + P().y end return s end)
each("tail", function (n) local p, q = P(1, 2), P(3, 4) for i = 1, n do p = p:add(q) if i % 9 == 0 then p = p + q end end return p.x .. ":" .. p.y end)
each("open", function (n) local s, max = 0, math.max for i = 1, n do s = s + max(i, P(i, 3):sum()) + select("#", P(i)) + #tostring(P) * 0 end return s end)

-- functions of many shapes; the object as an upvalue, a local, a field, a method
local K = 3
local shapes = {
  function (self, a, b) return a end, function (self) return self.k end,
  function (self, ...) return ... end, function (self, a, ...) return select("#", ...) + a end,
  function (...) return select("#", ...) end, function (self, a, b) self = a return self end,
  function (self, a, b) self.k = self.k + 1 return b end, function (self, a, b) return b, a end,
  function (self, a, b) K = K + 1 return K + a end, function () end,
  function (self, a, b) if a % 40 == 0 then return b end return a, b, self.k end,
  function (self, a, b) if a > 50 then return self(a - 40, b) end return a end,
  function (self, a, b, c, d) return d or c or b end, function (self, a) return tostring(a), 1 end,
  function (self, a, b) for i = 1, 3 do a = a + i end return a + self.k end,
  function (self, a, b) if a == 77 then look() end return a, b end,
  function (...) if select(2, ...) == 78 then look() end return ... end,
}
for k, f in ipairs(shapes) do
  local mt = {__call = f}
  local o = setmetatable({k = 1}, mt)
  local h = {o = o, m = o}
  local function str (...) local t = {...} for i = 1, select("#", ...) do local v = t[i] t[i] = v == o and "o" or v == h and "h" or tostring(v) end return table.concat(t, ",") end
  info = nil
  each(k, function (n, o)
    local s = ""
    for i = 1, n do
      local a, b, c = o(i, "x")
      local d = h.o(i)
      if i % 20 == 0 then s = s .. str(a, b, c, d) end
      o(i, 1, 2, 3)
    end
    return s
  end, o)
  each(k, function (n)
    local s = ""
    for i = 1, n do
      local a, b = o(i, i + 1)
      local function id () return b end
      if i % 16 == 0 then s = s .. str(a, id()) .. str(o(i)) end
      if (h:m(5)) == nil then s = s .. "-" end
    end
    return s
  end)
  local function call (a, b) return o(a, b) end
  local function call1 (a) local x = o(a, a) return x end
  each(k, function (n) local r for i = 1, n do r = str(call(i, 2)) .. str(call1(i)) end return r end)
  if info then print(info.extraargs, info.istailcall, info.func == f) end
end

-- exits inside of the function, and their frames
do
  local mt = {}
  local o = setmetatable({k = 1}, mt)
  local function loop (n, x)
    local s = 0
    for i = 1, n do s = s + o(i, x) end
    return s
  end
  local function tail (a, x) return o(a, x) end
  local function loop2 (n, x) local s = 0 for i = 1, n do s = s + tail(i, x) + 1 end return s end
  function deep (a)
    local i = debug.getinfo(2, "tfnS")
    return (debug.traceback("", 2):gsub("\n%s*%[C%].*", "")) .. i.extraargs .. tostring(i.istailcall) .. tostring(i.func == mt.__call)
  end
  local seen
  for _, f in ipairs{
    function (self, a, x) if a == x then seen = deep() end return self.k + a end,
    function (self, ...) local a, x = ... if a == x then seen = deep() end return self.k + a end,
    function (self, a, x) if a == x then self.k = 1.5 end return self.k + a end,
    function (self, a, x) if a == x then coroutine.yield(a) end return self.k + a end,
    function (self, a, x) if a == x then error("here") end return self.k + a end,
    function (self, a, x) if a == x then debug.sethook(function (e, l) seen = (seen or "") .. l debug.sethook() end, "l") end return self.k + a end,
  } do
    mt.__call = f o.k = 1 seen = nil
    for _, l in ipairs{loop, loop2} do
      for i = 1, 3 do l(90, 0) end
      local co = coroutine.create(l)
      print(coroutine.resume(co, 90, 70)) print(coroutine.resume(co)) print(seen)
      l(90, 0) print(pcall(l, 90, 60)) seen = nil
    end
  end
  -- another function or object, or none
  mt.__call = function (self, a) return a end
  for i = 1, 5 do loop(90) loop2(90) end
  mt.__call = function (self, a) return -a end print(loop(90), loop2(90), loop(90))
  mt.x = 1 mt.y = 2 mt.z = 3 print(loop(90), loop2(90), loop(90))
  mt.__call = math.type print(pcall(loop, 90)) mt.__call = nil print(pcall(loop, 90))
  mt.__call = setmetatable({}, {__call = function (a, b, c) return b == o and c + 1 end}) print(loop(90), loop2(90))
  mt.__call = function (self, a) return a end print(loop(90), loop2(90))
  local function var (f, n) local s = 0 for i = 1, n do s = s + f(i) end return s end
  for i = 1, 5 do pcall(var, o, 90) end
  for i = 1, 3 do for _, f in ipairs{o, function (a) return 2 * a end, setmetatable({}, {__call = function (s, a) return 3 * a end}), 5, {}, math.abs} do
    print(pcall(var, f, 90)) pcall(var, o, 90) end end
end
-- the metatable is changed in the middle, also by the function
do
  local mt = {}
  local o = setmetatable({}, mt)
  local function g (self, a) if a % 60 == 0 then mt.__call = function (self, a) return 1000 end end return a end
  mt.__call = g
  local function loop (n) local s = 0 for i = 1, n do s = s + o(i) + (o(1)) if i % 90 == 0 then mt.__call = g end end return s end
  for i = 1, 4 do print(loop(200)) end
end
-- an exit inside the function: its frame says that it was called by __call
do local getinfo = debug.getinfo
local p = setmetatable({k = 1}, {__call = function (self, a)
  if a == 70 then return self.k + #debug.traceback("x") * 0 + getinfo(1, "t").extraargs end return a + self.k end})
local function run (n) local s = 0 for i = 1, n do s = s + p(i) end return s end
for r = 1, 4 do print(run(80)) end
end
