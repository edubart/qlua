-- 'o:next():tag(i)', where 'tag' is no method and '__index' gives the object
-- itself, which has '__call'.  The object of this SELF is already in R[A]
-- (B == A), as a copy of a register of the dead frame of 'next' which the
-- frame of '__index' takes; and the function's result is R[A] again.  R[A] was
-- made a copy of itself, its value never stored, and the call used what the
-- slot had before ('copyslot').
local P = {}
local mt = {__index = function (t, k) if k == "tag" then return t end; return P[k] end,
            __call = function (self, me, x) self.n = self.n + x; return self end}
function P.next (s) local n = s.n; local r = s.nx; return r end
local x, y = setmetatable({n = 0, id = "x"}, mt), setmetatable({n = 0, id = "y"}, mt)
x.nx, y.nx = y, x
local function f (o, m)
  local r
  for i = 1, m do r = o:next():tag(i) end
  return r
end
for i = 1, 60 do
  x.n, y.n = 0, 0
  local ok, r = pcall(f, x, 50)
  print(i, ok, type(r) == "table" and r.id or r, x.n, y.n)
end

-- the usual null object: calls of a method of what a getter returns are lost
local calls = 0
local Null = setmetatable({name = "null"}, {__index = function (t, k) return t end,
                          __call = function (t) calls = calls + 1; return t end})
local App = {}; App.__index = App
function App:logger () local n = self.level; local l = self.log; return l end
local app = setmetatable({log = Null, level = 1}, App)
local function g (a, m) local r for i = 1, m do r = a:logger():debug("x") end return r end
for i = 1, 60 do
  calls = 0
  local ok, r = pcall(g, app, 40)
  print(i, ok, type(r) == "table" and rawget(r, "name") or r, calls)
end
