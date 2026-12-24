-- Fields of a table in an upvalue, and globals: read and written as those of a
-- table in a local, which is another one, or has others, late.
local P = {r = 1.5, k = 2.0, n = 3, s = "a", t = {5, 6}}
local Q = {n = 7, k = 1, r = 2.5, s = "b", t = {8}}
gi, gf = 0, 1.5

local function sum (n)
  local s = 0
  for i = 1, n do
    s = s + P.r * i - P.k / P.r + P.n + P.t[1]
    P.n = P.n + 1; gi = gi + 1; gf = gf + P.r
    if i % 7 == 0 then P.n = 3 end
  end
  return s, P.n, P.s, gi, gf
end
local function run (what)
  for _ = 1, 60 do sum(9) end
  print(what, sum(9))
end
local function try (what)
  for _ = 1, 60 do pcall(sum, 9) end
  print(what, pcall(sum, 9))
end

run "first"
P.r = 3; run "an integer for a float"
gf = 1; run "a global that is an integer first"
P, Q = Q, P; run "another table"
P.x1 = 1; P.x2 = 2; P.x3 = 3; run "a larger table"
P.k = nil; try "a field that is nil"
P = setmetatable({r = 1.5}, {__index = Q}); run "fields of its class"
P = setmetatable({}, {__index = function (_, k) return Q[k] end,
                      __newindex = function (_, k, v) rawset(Q, k, v + 1) end})
run "metamethods"
P = Q; run "the first one again"
P.n = "10"; run "a string"
gi = nil; try "a global that is nil"
gi = 1; run "and is there again"
setmetatable(_G, {__newindex = function (t, k, v) rawset(t, k, v * 2) end})
gi = nil; try "nil, with a metatable"
gi = 0; P = nil; try "no table"

-- the upvalue is set in the loop, and is a local of the running frame
do
  local T = {v = 1}
  local U = {v = 2.5}
  local function f (n)
    local s = 0
    for i = 1, n do
      s = s + T.v
      T.v = T.v + 1
      if i % 5 == 0 then T, U = U, T end
      s = s + T.v
    end
    return s
  end
  for _ = 1, 100 do f(20) end
  print(f(20), T.v, U.v)
  local function g (n)
    local X = {v = 100}
    if n == 3 then
      for k = 1, 9 do
        if debug.getupvalue(f, k) == "T" then
          debug.upvaluejoin(f, k, function () return X end, 1)
        end
      end
    end
    local a = f(20)
    return a, X.v
  end
  print(g(1)); print(g(3)); print(g(3))
end
