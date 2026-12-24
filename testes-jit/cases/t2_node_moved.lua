-- tier 2: the table of a global, a field or an '__index' gets another size after
-- the compilation: the nodes in the code are wrong from then on.  The next
-- version has the new ones (point t2.node.moved: tier 1's code, and the
-- '__index' function is not inlined any more).  With LUA_JIT_THRESHOLD=0:
-- decide: compiled 14, rejected 6; entries 1035; deopts 10; inlined: compiled 4,
local function f (x) assert(x); return x * 2.0 + 1.0 end
local function glob (...t)         -- (all compiled after their first iteration)
  local n, s = t[1], t[2]
  for i = 1, n do s = s * 0.5 + f(i); s = s + i * 0.25 end
  return s
end
local function fields (...t)
  local n, s, o = t[1], t[2], t[3]
  for i = 1, n do s = s * 0.5 + o.num; o.sum = s; s = s + i * 0.25; if o.str == s then s = 0.0 end end
  return s, o.sum
end
local M = {get = function (self, i) return self.num + i end}
local mt = {__index = function (t, k) return M[k] end}
local function method (...t)
  local n, s, o = t[1], t[2], t[3]
  for i = 1, n do s = s * 0.5 + o:get(i); s = s + i * 0.25 end
  return s
end
local function grow (t, name, n) for i = 1, n do t[name .. i] = i end end
local o = setmetatable({num = 1.5, sum = 0.0, str = "x"}, mt)
local function all (n)
  for r = 1, 8 do print(glob(n, 0.0), method(n, 0.0, o), fields(n, 0.0, o)) end
end
all(40)
grow(_G, "g", 100); grow(mt, "m", 100); grow(o, "o", 100)
all(40)
grow(_G, "gg", 300); grow(mt, "mm", 300); grow(o, "oo", 300)   -- (once more)
all(40)
