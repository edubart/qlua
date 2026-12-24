-- Tier 2 inlining: one section per property of a call that code without a
-- frame can get wrong (missing arguments and results, stores, writes to
-- parameters, loops, upvalues).  The callees' guards fail while the region
-- runs (an upvalue's type changes between calls of the loop function, the
-- region being entered at the first back-edge), so that the way out is taken
-- from inside the inlined body.
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function S(...)
  local t = table.pack(...)
  for i = 1, t.n do
    local v = t[i]
    t[i] = (math.type(v) == "float") and string.format("%.14g", v) or
           (type(v) == "table") and "tbl" or tostring(v)
  end
  return table.concat(t, ",")
end

-- nparams: a parameter with no argument is nil in stock; the
-- spliced body would read the stale slot above the argument (here a
-- temporary of the expression just before the call)
local function sec(x, y) return y end
local function nparams(n)
  local o, s = {}, 0
  for i = 1, n do
    s = s + (i * (i * (i * (i + 1))))
    o[i] = sec(i)
  end
  local c = 0
  for i = 1, n do if o[i] ~= nil then c = c + 1 end end
  return s, c
end

-- nres: the second result of a one-result callee is nil in
-- stock; the spliced body leaves the argument there
local function one(x) return x * 2 end
local function nres(n)
  local o, s = {}, 0
  for i = 1, n do
    local a, b = one(i)
    s = s + a
    o[i] = b
  end
  local c = 0
  for i = 1, n do if o[i] ~= nil then c = c + 1 end end
  return s, c
end

-- (array reads in a body are typed by the table's array part when the
-- table comes from an upvalue: T3, T4 and T hold integers but for one
-- element, whose read fails its guard inside the region)

-- param: the callee writes its parameter, then a read fails
-- its guard (T3[8], a float): a restart would pass the written value to
-- the real call
local T3 = {1, 2, 3, 4, 5, 6, 7, 0.5, 9, 10, 11, 12}
local function pw(t, x) x = x * 2; return x + t[x] end
local function param(n)
  local s = 0
  for i = 1, n do s = s + pw(T3, i) end
  return s
end

-- set: the callee stores, then a read fails its guard
-- (T4[7]): a restart would store twice
local T4
local function st(t, i) t[1] = t[1] + 1; return i + t[i + 1] end
local function set(n)
  T4 = {0, 1, 2, 3, 4, 5, 0.5, 7}
  local s = 0
  for i = 1, n do s = s + st(T4, i) end
  return s, T4[1]
end

-- restart and ret: the body's array read fails its guard
-- at T[5] (a table with __mul) inside the region, after inlined calls
-- for T[2] to T[4]; the real call after the restart shows the callee's
-- frame to the metamethod (debug.getlocal of its temporaries).  The slots the call has not
-- written yet hold what stock leaves there: in 'restart', the caller's
-- temporaries of the statement before the call (held in registers by the
-- region: stored at the CALL); in 'ret', the callee's own temporaries of
-- the previous (inlined) call (stored when the region leaves the body).
-- (floats: all of them fit in registers, 7 float pairs at most)
local seen
local tbl = setmetatable({}, {__mul = function (a, b)
  local o = {}
  for k = 1, 4 do  -- (the callee's slots within the caller's frame)
    local nm, v = debug.getlocal(2, k)
    if nm and (nm ~= "(temporary)" or STRIPPED) then o[#o + 1] = S(v) end
  end
  seen = table.concat(o, " ")
  return 0
end})
local T = {1.5, 2.5, 3.5, 4.5, tbl, 6.5}
local function h(t, x) local a = t[x] * 0.5; local b = a + 0.25; local c = b - 1.5; return c end
local function restart(n)
  local s = 0.0
  for i = 1, n do
    s = s + (i + 0.5) * ((i + 1.5) * ((i + 2.5) * ((i + 3.5) * (i + 4.5))))
    s = s + h(T, i)
  end
  return s
end
local function ret(n)
  local s = 0.0
  for i = 1, n do s = s + h(T, i) end
  return s
end

case("t2inl-mut", function (it)
  local r1 = S(nparams(8)) .. " | " .. S(nres(8))
  local p1 = param(6)
  local s1 = S(set(6))
  seen = nil
  local q1 = restart(6)
  local w1 = seen
  seen = nil
  local q2 = ret(6)
  return r1 .. " | " .. S(p1) .. " | " .. s1 .. " | " ..
         S(q1) .. " " .. tostring(w1) .. " | " .. S(q2) .. " " .. tostring(seen)
end)
