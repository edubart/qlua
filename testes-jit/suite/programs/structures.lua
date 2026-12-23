-- Data structures as people write them in Lua: with metatables, closures,
-- methods and plain tables.
local L = dofile "../_lib.lua"
local rnd = L.random(99)

-- a red-black tree with __index, __newindex, __len and __pairs
local Tree = {}
do
  local mt, RED, BLACK = {}, true, false
  local root, count = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
  local function isred(n) return n ~= nil and n.color == RED end
  local function left(h) local x = h.right; h.right = x.left; x.left = h; x.color = h.color; h.color = RED; return x end
  local function right(h) local x = h.left; h.left = x.right; x.right = h; x.color = h.color; h.color = RED; return x end
  local function put(t, h, k, v)
    if h == nil then count[t] = count[t] + 1; return {key = k, value = v, color = RED} end
    if k < h.key then h.left = put(t, h.left, k, v) elseif k > h.key then h.right = put(t, h.right, k, v) else h.value = v end
    if isred(h.right) and not isred(h.left) then h = left(h) end
    if isred(h.left) and isred(h.left.left) then h = right(h) end
    if isred(h.left) and isred(h.right) then h.color, h.left.color, h.right.color = RED, BLACK, BLACK end
    return h
  end
  function mt:__index(k) local n = root[self] while n do if k == n.key then return n.value elseif k < n.key then n = n.left else n = n.right end end end
  function mt:__newindex(k, v) local r = put(self, root[self], k, v); r.color = BLACK; root[self] = r end
  function mt:__len() return count[self] end
  function mt:__pairs() local function walk(n) if n then walk(n.left); coroutine.yield(n.key, n.value); walk(n.right) end end return coroutine.wrap(function() walk(root[self]) end) end
  function Tree.new() local t = setmetatable({}, mt); count[t] = 0; return t end
  function Tree.depth(t) local function d(n) return n and 1 + math.max(d(n.left), d(n.right)) or 0 end return d(root[t]) end
end
local t, sum = Tree.new(), 0
for i = 1, 500 do local k = rnd(300); t[k] = (t[k] or 0) + i end
local last, sorted = -1, true
for k, v in pairs(t) do if k <= last then sorted = false end last = k; sum = (sum * 3 + k * v) % 1000003 end
print(#t, sorted, sum, Tree.depth(t) <= 18, t[1000])
local s = Tree.new() for w in ("the quick brown fox jumps over the lazy dog and the cat"):gmatch "%a+" do s[w] = (s[w] or 0) + 1 end
local o = {} for k, v in pairs(s) do o[#o + 1] = k .. v end print(table.concat(o, " "))

-- a linked list, a deque, a ring buffer
local List = {}; List.__index = List
function List.new(...) local l = setmetatable({n = 0}, List); for _, v in ipairs{...} do l:push(v) end return l end
function List:push(v) local node = {v = v}; if self.tail then self.tail.next = node; node.prev = self.tail else self.head = node end self.tail = node; self.n = self.n + 1; return self end
function List:remove(node) if node.prev then node.prev.next = node.next else self.head = node.next end if node.next then node.next.prev = node.prev else self.tail = node.prev end self.n = self.n - 1 end
function List:iter() local n = self.head return function() local c = n; if c then n = c.next; return c.v, c end end end
function List:reverse() local n = self.head; self.head, self.tail = self.tail, self.head while n do n.next, n.prev = n.prev, n.next; n = n.prev end return self end
function List.__eq(a, b) local x, y = a.head, b.head while x and y do if x.v ~= y.v then return false end x, y = x.next, y.next end return x == y end
function List.__concat(a, b) local r = List.new() for v in a:iter() do r:push(v) end for v in b:iter() do r:push(v) end return r end
function List:__tostring() local r = {} for v in self:iter() do r[#r + 1] = tostring(v) end return "[" .. table.concat(r, ",") .. "]" end
local l = List.new(1, 2, 3) .. List.new("a", 2.5); for i = 1, 40 do l:push(i % 5) end
for v, n in l:iter() do if v == 0 or v == 3 then l:remove(n) end end
print(tostring(l), l.n, l == l:reverse():reverse(), l == List.new(1), tostring(List.new(1, 2):reverse()))
local function ring(cap) local b, first, n = {}, 0, 0 return {push = function(v) if n == cap then first = (first + 1) % cap; n = n - 1 end b[(first + n) % cap] = v; n = n + 1 end, pop = function() if n == 0 then return nil end local v = b[first]; b[first] = nil; first = (first + 1) % cap; n = n - 1; return v end, len = function() return n end} end
local r, h = ring(8), 0 for i = 1, 300 do r.push(i); if i % 3 == 0 then h = (h * 31 + (r.pop() or -1)) % 100003 end end print(h, r.len(), r.pop())

-- LRU cache, memoize, set algebra, trie, priority queue, matrix with cached rows
local function lru(max) local map, list, hits, miss = {}, List.new(), 0, 0 return function(k, make) local e = map[k]; if e then hits = hits + 1; list:remove(e) else miss = miss + 1; e = {v = {k = k, val = make(k)}} if list.n >= max then map[list.head.v.k] = nil; list:remove(list.head) end end list:push(e.v); map[k] = list.tail; return e.v.val, hits, miss end end
local c, a, b, d = lru(10) for i = 1, 400 do a, b, d = c(rnd(14), function(k) return k * k end) end print(a, b, d)
local calls = 0 local function memo(f) local m = {} return function(n) local v = m[n]; if v == nil then calls = calls + 1; v = f(n); m[n] = v end return v end end
local fib; fib = memo(function(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end) print(fib(80), calls, fib(80), calls)
local Set = {}; Set.__index = Set; local function set(t) local s = setmetatable({}, Set) for _, v in ipairs(t) do s[v] = true end return s end
Set.__add = function(a, b) local r = set{} for k in pairs(a) do r[k] = true end for k in pairs(b) do r[k] = true end return r end; Set.__mul = function(a, b) local r = set{} for k in pairs(a) do if rawget(b, k) then r[k] = true end end return r end
Set.__sub = function(a, b) local r = set{} for k in pairs(a) do if not rawget(b, k) then r[k] = true end end return r end; Set.__le = function(a, b) for k in pairs(a) do if not rawget(b, k) then return false end end return true end; Set.__lt = function(a, b) return a <= b and not (b <= a) end; Set.__len = function(a) local n = 0 for _ in pairs(a) do n = n + 1 end return n end
Set.__tostring = function(a) local t = {} for k in pairs(a) do t[#t + 1] = k end table.sort(t) return "{" .. table.concat(t, " ") .. "}" end
local e, p7 = {}, {} for i = 1, 60 do if i % 2 == 0 then e[#e + 1] = i end if i % 7 == 0 then p7[#p7 + 1] = i end end e, p7 = set(e), set(p7)
for _ = 1, 10 do local u = (e + p7) - (e * p7); if _ == 10 then print(tostring(u), #u, e * p7 <= e, e < e, e <= e, p7 < e) end end
local trie = {} local function add(w) local n = trie for ch in w:gmatch "." do n[ch] = n[ch] or {}; n = n[ch] end n.count = (n.count or 0) + 1 end local function words(n, pre, out) if n.count then out[#out + 1] = pre .. ":" .. n.count end for i = 97, 122 do local ch = string.char(i) if n[ch] then words(n[ch], pre .. ch, out) end end return out end
for w in ("a an ant and any be bee been and an a"):gmatch "%a+" do add(w) end print(table.concat(words(trie, "", {}), " "))
local PQ = {}; PQ.__index = PQ function PQ.new(cmp) return setmetatable({cmp = cmp or function(a, b) return a < b end}, PQ) end
function PQ:push(v) local i = #self + 1; self[i] = v while i > 1 do local p = i // 2 if not self.cmp(self[i], self[p]) then break end self[i], self[p] = self[p], self[i]; i = p end end
function PQ:pop() local n = #self if n == 0 then return end local top = self[1]; self[1] = self[n]; self[n] = nil; n = n - 1; local i = 1 while true do local l, m = 2 * i, i if l <= n and self.cmp(self[l], self[m]) then m = l end if l < n and self.cmp(self[l + 1], self[m]) then m = l + 1 end if m == i then break end self[i], self[m] = self[m], self[i]; i = m end return top end
for _, cmp in ipairs{false, function(a, b) return a > b end} do local q, ok, prev = PQ.new(cmp or nil), true for i = 1, 300 do q:push(rnd(1000) / (i % 3 + 1)) end for i = 1, 300 do local v = q:pop() if prev and (cmp and v > prev or not cmp and v < prev) then ok = false end prev = v end print(ok, q:pop()) end
local M = setmetatable({}, {__index = function(t, i) local row = setmetatable({}, {__index = function(r, j) local v = i * 100 + j; rawset(r, j, v); return v end}); rawset(t, i, row); return row end}) local x = 0 for k = 1, 3 do for i = 1, 10 do for j = 1, 10 do x = x + M[i][j] end end end print(x, rawget(M, 11), M[3][4])

-- class libraries of three styles: closures, metatables with super, mixins and properties
local function Account(b) local self = {}; local log = {} function self.deposit(v) b = b + v; log[#log + 1] = v; return self end function self.withdraw(v) if v > b then error(("insufficient funds: %g < %g"):format(b, v), 2) end b = b - v; log[#log + 1] = -v; return self end function self.balance() return b, #log end return self end
local acc = Account(10) for i = 1, 60 do pcall(acc.withdraw, i % 13); acc.deposit(i % 5 + 0.5) end print(acc.balance()); print(pcall(function() acc.withdraw(1e6) end))
local Object = {}; Object.__index = Object function Object:extend() local cls = {} for k, v in pairs(self) do if k:find "^__" then cls[k] = v end end cls.__index = cls; cls.super = self; return setmetatable(cls, self) end function Object:is(T) local mt = getmetatable(self) while mt do if mt == T then return true end mt = getmetatable(mt) end return false end Object.__call = function(cls, ...) local o = setmetatable({}, cls); if o.new then o:new(...) end return o end
local Shape = Object:extend() function Shape:new(n) self.name = n end function Shape:area() return 0 end function Shape:__tostring() return ("%s %.2f"):format(self.name, self:area()) end
local Circle = Shape:extend() function Circle:new(r) Circle.super.new(self, "circle"); self.r = r end function Circle:area() return math.pi * self.r ^ 2 end
local Rect = Shape:extend() function Rect:new(w, h) Rect.super.new(self, "rect"); self.w, self.h = w, h end function Rect:area() return self.w * self.h end
local Square = Rect:extend() function Square:new(w) Rect.new(self, w, w); self.name = "square" end
local shapes, total = {}, 0 for i = 1, 90 do shapes[i] = i % 4 == 0 and Shape "none" or i % 4 == 1 and Circle(i / 10) or i % 4 == 2 and Rect(i, 2) or Square(i) end
for r = 1, 5 do for _, sh in ipairs(shapes) do total = total + sh:area(); if sh:is(Rect) then total = total - 1 end end end print(("%.6f"):format(total), tostring(shapes[1]), tostring(shapes[3]), shapes[3]:is(Shape), shapes[2]:is(Square), shapes[4]:is(Object))
local function property(cls) local get, set = {}, {} cls.__index = function(o, k) local g = get[k]; if g then return g(o) end return cls[k] end cls.__newindex = function(o, k, v) local s = set[k]; if s then s(o, v) else rawset(o, k, v) end end return get, set end
local Temp = {} local get, set = property(Temp) function get.f(o) return o.c * 9 / 5 + 32 end function set.f(o, v) o.c = (v - 32) * 5 / 9 end function Temp:warm(d) self.c = self.c + d; return self.f end
local tt = setmetatable({c = 100}, Temp) local acc2 = 0 for i = 1, 50 do acc2 = acc2 + tt:warm(1); if i % 10 == 0 then tt.f = 212 end end print(acc2, tt.f, tt.c)
