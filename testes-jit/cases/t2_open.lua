-- open and tail calls of builtins in regions: 'f(x, g(y))', 'return g(y)',
-- '{g(y)}' have one result as long as 'g' is the function expected.  What
-- follows such a call finds L->top as tier 1 leaves it
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local sin, abs, floor, max, sqrt = math.sin, math.abs, math.floor, math.max, math.sqrt
local rsin = math.sin
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = math.type(t[i]) == "float" and string.format("%.12g", t[i]) or tostring(t[i])
  end
  return t.n .. ":" .. table.concat(t, ",")
end
local function count (...) return select("#", ...) end
local function id (...) return ... end
local function three (x) return x, "b", "c" end
local function none () end

-- what takes the result: another builtin, Lua functions with fixed and with
-- variable arguments, C functions, a constructor, a return
local function outer (n, f, g)
  local r, s, c = 0.0, 0, 0
  for i = 1, n do
    r = max(r, abs(f(i * 0.5)))
    r = r + floor(sqrt(i + 0.5)) * 0.25
    s = s + count(1, 2, abs(-i))
    c = c + select("#", i, i, abs(-i))
    local t = {i, abs(-i)}
    s = s + #t + t[2]
    r = r + g(i, sqrt(i * 1.0))
  end
  return r, s, c
end
case("open.uses", function () return show(outer(40, rsin, function (a, b) return a * b end)) end)

-- tail calls: in a callee that is inlined, in the region's own function, in a
-- vararg function, with upvalues to close
local function tsin (x) return sin(x) end
local function tmax (x, y) return max(x, y) end
local function nest (x) return floor(abs(sin(x)) * 100) end
local function cap (x) local u = x; local f = function () u = u + 1 return u end; f(); return abs(u) end
local function va (...) local a, b = ...; return abs(a - b) end
case("tail.inlined", function ()
  local s = 0.0
  for i = 1, 40 do s = s + tsin(i * 0.5) + tmax(i, 20) + nest(i * 0.25) end
  return show(s)
end)
case("tail.own", function () return show(tsin(1.5)) .. show(tmax(1, 2)) .. show(nest(3.0)) .. show(cap(-4)) .. show(va(1, 5.5, 3)) end)
case("tail.count", function () return count(tsin(1.5)) .. count(nest(1.0)) .. count(cap(1)) .. count(va(1, 2)) end)

-- a function in the place of the builtin late, with any number of results
for _, late in ipairs{10, 39, 40} do
  for k, other in ipairs{three, none, id, function (x) return -x end} do
    local function run ()
      local G = {sin = math.sin, abs = math.abs}
      local function leaf (x) return G.sin(x) end
      local r = {}
      for i = 1, 40 do
        if i == late then G.sin, G.abs = other, other end
        r[#r + 1] = count(G.sin(i * 0.5))
        r[#r + 1] = count(leaf(i * 0.5))
        r[#r + 1] = count(i, i, G.abs(-i))
        r[#r + 1] = show(leaf(i + 0.25))
        local t = {G.sin(i * 0.5)}
        r[#r + 1] = #t
      end
      return table.concat(r, " ")
    end
    case("late " .. late .. " " .. k, run)
  end
end

-- the same in loops of numbers, all in registers; operands of two types, for
-- which there is no code: the region must not take one result for granted
for _, late in ipairs{39, 60} do
  for k, other in ipairs{three, none, id, function (x) return -x, 5 end, function () return "7" end,
                       function (x) return x, 1000 end} do
    case("numbers " .. late .. " " .. k, function ()
      local G = {sin = math.sin, max = math.max}
      local function leaf (x) return G.sin(x) end
      local function two (x, y) return G.max(x, y) end
      local function loop (n)
        local a, b, c = 0.0, 0.0, 0.0
        for i = 1, n do
          if i == late then G.sin, G.max = other, other end
          a = a + leaf(i * 0.5) * 2.0
          b = b + abs(G.sin(i * 0.25)) * 0.5 + a * a
          c = c * 0.5 + abs(G.max(i, i * 0.5)) + b * 0.25
          c = c + max(1.0, two(i, i + 0.5)) + abs(two(i, 0.5))
        end
        return a, b, c
      end
      local function loop2 (n)
        local c = 0.0
        for i = 1, n do
          if i == late then G.max = other end
          c = c * 0.5 + abs(G.max(i, i * 0.5)) + c * 0.25 - c * 0.125
        end
        return c
      end
      local function loop3 (n)
        local c, d = 0, 0
        for i = 1, n do
          if i == late then G.max = other end
          c = c + max(1, G.max(i, i * 0.5)); d = d + i + c - (c & 3)
        end
        return c, d
      end
      return show(pcall(loop, 60)) .. show(pcall(loop2, 60)) .. show(pcall(loop3, 60))
    end)
  end
end

-- known by its name only, then found in an '__index' function that is inlined: a
-- Lua function, inlined if it has one result; the result goes to a call, a
-- constructor and a return
for k, other in ipairs{three, none, id, function (x) return x, 1000 end, function (x, y) return x * y end} do
  local G = {max = other, sin = other}
  local lib = setmetatable({}, {__index = function (t, k) return G[k] end})
  local function leaf (x) local l = lib; return max(1, l.max(x, 2)) end
  local function loop (n)
    local c, d = 0, 0
    for i = 1, n do c = c + leaf(i); d = d + i + c - (c & 3) end
    return c, d
  end
  case("by name " .. k, function () return show(pcall(loop, 60)) end)
  local function both (x) local l = lib; return x, l.max(x, 2) end
  local function loop2 (n)
    local c, d = 0, 0
    for i = 1, n do local l = lib; c = c + #{i, l.max(i, 2)}; d = d + i + c - (c & 3) + select("#", both(i)) end
    return c, d
  end
  case("by name, others " .. k, function () return show(pcall(loop2, 60)) end)
end

local function second (a, b) return b end
-- an operand of another type than the code before it lets expect.  (Not under
-- its own name, for which tier 1 has code that calls nothing else)
for k, other in ipairs{three, none, id, function () return 5, 1000 end} do
  for i = 1, 200 do other(i, i) end   -- (compiled: its return leads back to the region)
  case("branches " .. k, function ()
    local G = {mx = math.max}
    local function loop (n, G)
      local c, d = 0, 0
      for i = 1, n do
        if i == 50 then G.mx = other end
        local x = i * 0.5
        if i % 4 == 0 then x = i; d = d + x
        else
          c = c + max(1, G.mx(x, i)); d = d + c
          c = c + (second(1, G.mx(x, i)) or 7)
        end
      end
      return c, d
    end
    return show(pcall(loop, 60, G))
  end)
end
-- (three operands: of two types there is no code for them)
for k, other in ipairs{three, none, id, function () return 5, 1000 end} do
  for i = 1, 200 do other(i, i) end   -- (compiled: its return leads back to the region)
  case("branches of three " .. k, function ()
    local G = {mx = math.max}
    local function loop (n, G)
      local c, d = 0, 0
      for i = 1, n do
        if i == 50 then G.mx = other end
        local x = i * 0.5
        if i % 4 == 0 then x = i; d = d + x
        else
          c = c + max(1, G.mx(x, i, 7)); d = d + c
          c = c + (second(1, G.mx(x, i, 7)) or 7)
        end
      end
      return c, d
    end
    return show(pcall(loop, 60, G))
  end)
end

-- the types change late: strings, integers, errors with their traceback
local function mixed (t)
  local r = 0
  for i = 1, #t do r = max(r, abs(t[i])) end
  return r
end
local function leafm (x) return abs(x) end
local function mixed2 (t) local r = {} for i = 1, #t do r[i] = show(leafm(t[i])) end return table.concat(r, " ") end
local T = {}
for i = 1, 50 do T[i] = -i * 0.5 end
local T2 = table.move(T, 1, 40, 1, {})
for i = 41, 60 do T2[i] = i % 3 == 0 and "0x1F" or i % 3 == 1 and -i or i * -0.25 end
local T3 = table.move(T, 1, 50, 1, {}); T3[51] = {}
local function tb (f, ...)
  return select(2, xpcall(f, function (m) return (debug.traceback(m):gsub("\n%s*", "|"):gsub("0x%x+", "PTR")) end, ...))
end
for k, t in ipairs{T, T2, T3} do
  case("types " .. k, function () return show(tb(mixed, t)) end)
  case("types leaf " .. k, function () return show(tb(mixed2, t)) end)
end

-- a builtin that calls no Lua leaves no mark; one that raises shows the frames
case("tail.trace", function ()
  local function leaf (x) return sqrt(x) end
  local function loop (n, bad) local s = 0.0 for i = 1, n do s = s + leaf(i == bad and "x" or i * 0.5) end return s end
  return show(tb(loop, 40)) .. show(tb(loop, 40, 33))
end)
case("frames", function ()
  local seen
  local function leaf (x, f) if f then seen = debug.traceback("t"):gsub("\n%s*", "|") end return abs(x) end
  local s = 0
  for i = 1, 40 do s = s + leaf(-i, i == 35) end
  return show(s, seen)
end)

-- hooks: a call of a C function has a call event, the caller's return one
case("hooks", function ()
  local ev, n = {}, 0
  local function leaf (x) return abs(x) end
  local function hook (e) n = n + 1; ev[n] = e .. ":" .. tostring(debug.getinfo(2, "n").name) end
  local s = 0
  for i = 1, 40 do
    if i == 30 then debug.sethook(hook, "cr") end
    s = s + leaf(-i) + max(1, abs(-i))
    if i == 32 then debug.sethook() end
  end
  return show(s) .. table.concat(ev, " ")
end)
-- the function, late another one, gives more or fewer results; its arguments have two types
for _, name in ipairs{"fmod", "atan", "log"} do
  local run, set = load([[local f, floor = ...
    local function sum (...) local a, b, c = ... return a + (b or 9) + (c and 70 or 0) end
    return function (n)
      local r = 0
      for i = 1, n do
        local x, y = i * 0.5, 2 if i % 2 == 0 then x = i end
        r = r + sum(i, f(x, y))
      end
      return r
    end, function (h) f = h end]])(math[name])
  local a for r = 1, 5 do a = run(50) end
  for _, h in ipairs{function (x) return x, "b", 3 end, function () end, function (x) return -x end} do
    set(h) print(name, a, pcall(run, 50)) set(math[name]) run(50) run(50)
  end
end
