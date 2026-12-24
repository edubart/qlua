-- tier 2: 'assert' of a true value is no call, and globals of inlined callees
-- (tr_true, tm_bglobal, tr_setfn; facts LY_GLOBAL)
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function where (e)
  return tostring(e):gsub("0x%x+", "PTR")
end
local function trace (f, ...)
  return select(2, xpcall(f, function (m)
    return where(debug.traceback(tostring(m))):gsub("\n%s*", "|") end, ...))
end

-- numbers of arguments and of results; what comes back
local function shapes (n, x, y)
  local a, b, c, d, e, f, g, h
  for i = 1, n do
    assert(x); assert(x, "m"); assert(x, "m", y)
    a = assert(x)
    b, c = assert(x, y)
    d, e, f = assert(x, y)
    g, h = assert(i + 0.5, x)
    x = a; y = c
  end
  return a, b, c, d, e, f, g, h
end
for _, x in ipairs{true, 1, 0, 1.5, "s", ""} do
  case("assert.shapes " .. tostring(x), function () return shapes(9, x, 7) end)
end
case("assert.shapes nil", function () return shapes(9, true, nil) end)

-- false and nil late: the message, the value, the traceback
local function check (v, m) assert(v, m); return v end
local function sum (t, m)
  local s = 0
  for i = 1, #t do s = s + check(t[i], m) + i * 0.5 end
  return s
end
for _, bad in ipairs{false, "nil"} do
  for _, m in ipairs{"text", 42, false} do
    case("assert.bad " .. tostring(bad) .. tostring(m), function (it)
      local t = {}
      for i = 1, 12 do t[i] = i end
      setmetatable(t, {__len = function () return 12 end})
      if it % 5 == 0 then t[9] = nil; if bad == false then t[9] = false end end
      return trace(sum, t, m or nil)
    end)
  end
end
case("assert.none", function (it)
  local function f (n) for i = 1, n do if i == 8 then assert() end end end
  return trace(f, 9)
end)

-- another 'assert' at any time: a store to the table, in the function, in the
-- callee, through rawset; another table by '_ENV'
local real = assert
local function mine (v, m) return "mine", v, m end
local env = setmetatable({assert = real, x = 1, y = 2, z = 3}, {__index = _G})
local f1 = load([[
  local function g (v) local a = assert(v, 1); local b = assert(v, 2); return a, b end
  local function s (v, w)            -- stores between two calls
    local a = assert(v, 1)
    if w then assert = w end
    local b = assert(v, 2)
    return a, b
  end
  return function (n, at, mine, real)
    local a, b, c, d
    for i = 1, n do
      a, b = g(i)
      c = assert(i, 3)
      if i == at then assert = mine end
      d = assert(i, 4)
      a = s(i, i == at + 2 and real)
    end
    assert = real
    return a, b, c, d
  end, function (n, at, mine, real)
    local r = 0
    for i = 1, n do
      local a, b = s(i, i == at and mine)
      r = (a == b) and r + 1 or r + 100
      assert = real
    end
    return r
  end]], "=f1", "t", env)
local loop1, loop2 = f1()
for _, at in ipairs{0, 5, 19, 20} do
  case("assert.replaced " .. at, function () return loop1(20, at, mine, real) end)
  case("assert.replaced2 " .. at, function () return loop2(20, at, mine, real) end)
end
local f2 = load([[
  local _ENV, other = ...
  local home = _ENV
  local function g (v) return (assert(v, 1)) end
  return function (n, at)
    local s = ""
    for i = 1, n do
      local a = g(i); local b = (assert(i, 2))
      if i == at then _ENV = other end
      local c = g(i); local d = (assert(i, 2))
      if i >= at - 1 then s = s .. a .. b .. c .. d end
    end
    _ENV = home
    return s
  end]], "=f2", "t", _G)(env, {assert = mine})
for _, at in ipairs{0, 5, 20, 30} do
  case("assert.env " .. at, function () return f2(20, at) end)
end

-- the same in loops with enough in registers: between two calls 'assert' (its
-- table: point t2.fact.tmset) or '_ENV' (t2.mm.upv) changes
local f3 = load([[
  local _ENV, other = ...
  local home = _ENV
  local function g (v) return (assert(v, 1)) end
  local function work (s, i) s = s + i * 0.5; s = s * 0.5; return s - i * 0.25 end
  return function (...)                -- (compiled after an iteration)
    local n, at, mine, real = ...
    local s = 0.0
    for i = 1, n do
      s = s + i * 0.5; s = s * 0.5; s = s - i * 0.25
      local c = assert(i, 3)
      if i == at then assert = mine end
      local d = assert(i, 4)
      s = s + i * 0.5; s = s * 0.5; s = s - i * 0.25
      if i == at then assert = real; return s, c, d end
    end
  end, function (...)
    local n, at = ...
    local s, g = 0.0, g                -- ('g' in a slot, not in an upvalue)
    for i = 1, n do
      s = s + i * 0.5; s = s * 0.5; s = s - i * 0.25
      local c, e = assert(i, 3), g(i)
      if i == at then _ENV = other end
      local f, d = g(i), assert(i, 4)
      s = s + i * 0.5; s = s * 0.5; s = s - i * 0.25
      if i == at then _ENV = home; return s, c, d, e, f end
    end
  end]], "=f3", "t", _G)
local loop3, loop4 = f3(env, {assert = mine})
for _, at in ipairs{1, 9, 20} do
  case("assert.store " .. at, function () return loop3(20, at, mine, real) end)
  case("assert.newenv " .. at, function () return loop4(20, at) end)
end

-- the global of a callee: its table gets another size, loses the key, has
-- another one where it was, is none
local function glob (E)
  return load([[
    local _ENV = ...
    local function g (v) local t = val; return t and t + v or v end
    return function (...)              -- (compiled after an iteration)
             local n, h, x = ...
             local s = 0
             for i = 1, n do
               s = s + i; s = s * 2 - s; s = s + g(i) - i
               if i == 4 and h then h(x) end
             end
             return s
           end,
           function (e) _ENV = e end]], "=glob", "t")(E)
end
local names = {}
for i = 1, 40 do names[i] = "k" .. i end
for _, what in ipairs{"grow", "nil", "other", "bigger", "number", "none", "index"} do
  case("glob." .. what, function (it)
    local E = {val = 10, a = 1, b = 2, c = 3}
    local f, set = glob(E)
    local r = {}
    for i = 1, 4 do r[i] = f(20, i == 4 and set, E) end
    if what == "grow" then for i = 1, 40 do E[names[i]] = i end; r[5] = f(9)
    elseif what == "nil" then E.val = nil; r[5] = f(9)
    elseif what == "other" then       -- same size, any other keys
      for i = 1, 40 do
        set{[names[i]] = 1, [names[i % 40 + 1]] = 2, a = 1, val = i}; r[4 + i] = f(9)
        set{[names[i]] = 1, [names[i % 40 + 1]] = 2, a = 1, b = 5}; r[4 + i] = r[4 + i] + f(9)
      end
    elseif what == "bigger" then      -- the same node of a larger table
      for i = 1, 40 do
        local e = {val = i, [names[i]] = 1, [names[i % 40 + 1]] = 2, a = 1, b = 2}
        set(e); r[4 + i] = f(9)
        for k = 1, 3 do e[names[(i + k) % 40 + 1]] = k end; e.val = nil; r[4 + i] = r[4 + i] + f(9)
      end
    elseif what == "number" then r[5] = where(select(2, pcall(f, 9, set, 17)))
    elseif what == "none" then r[5] = where(select(2, pcall(f, 9, set, nil)))
    else E.val = nil; setmetatable(E, {__index = {val = 3}}); r[5] = f(9) end
    return table.concat(r, " ")
  end)
end

-- hooks: calls of 'assert' are seen
case("assert.hook", function ()
  local n = 0
  local function f (k)
    for i = 1, k do
      if i == 10 then debug.sethook(function ()
        if debug.getinfo(2, "f").func == real then n = n + 1 end end, "c") end
      check(i); assert(i)
    end
    debug.sethook()
  end
  f(20)
  return n
end)

-- a store to an upvalue changes the table of a function that is known, as both
-- are one variable (point t2.glob.upv)
do
  local real = math.max
  local function make ()
    local M, N = {max = real}, 0
    return function (n, A, B)
      local s = 0
      for i = 1, n do
        N = A; s = s + M.max(i, 3)
        N = B; s = s + M.max(i, 3)
      end
      return s
    end
  end
  local A, B = {max = real}, {max = math.min}
  for r = 1, 3 do
    local f, g = make(), make()
    for _ = 1, 100 do f(20, A, A) end
    debug.upvaluejoin(g, 1, g, 2)
    for _, w in ipairs{A, B, A} do print(r, f(20, A, w), g(20, A, w), g(5, w, w)) end
  end
  local src = [[local N, real = ...; return function (n, A, B)
    local s = 0
    for i = 1, n do N = A; s = s + max(i, 3); N = B; s = s + max(i, 3) end
    return s end]]
  for r = 1, 3 do
    local f, g = load(src, "=f", "t", {max = real})(1), load(src, "=f", "t", {max = real})(1)
    for _ = 1, 100 do f(20, A, A) end
    debug.upvaluejoin(g, 2, g, 1)
    for _, w in ipairs{A, B, A} do print(r, g(20, A, w), g(5, w, w)) end
  end
end
