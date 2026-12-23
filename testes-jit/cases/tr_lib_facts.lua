-- tier 2: what a region believes of 'M.f' (tr_lib.lua), where only the belief is
-- wrong: two fields with one function, one table under two names, closures with
-- other environments at one place, upvalues set or joined between two calls, a
-- second half that is reached by a jump, errors and hooks between the halves
local floor, ceil, abs = math.floor, math.ceil, math.abs
local function run (name, f, ...)
  for i = 1, 40 do f(false, ...) end
  local r = table.pack(pcall(f, true, ...))
  print(name, table.unpack(r, 1, r.n))
end

-- two fields, and two tables, with the same function: each has a fact of its own
M = {f = floor, g = floor, x = 1}; L = {f = floor, g = floor, x = 1}
local function two (late)
  local s = 0
  for i = 1, 9 do
    s = s * 3 + M.f(i + 0.5); s = s * 3 + M.g(i + 0.5); s = s * 3 + L.f(i + 0.5)
    s = s * 3 + L.g(i + 0.5)
  end
  return s
end
run("same", two)
M.g = ceil; run("second field", two); M.g = floor
L.f = ceil; run("second table", two); L.f = floor
L = {f = floor, g = ceil, x = 1}; run("another table", two)
L = M; run("one table", two)

-- the environment of the function that runs, set between two calls; and of an
-- inlined callee
local src = [[
local _ENV, other = ...; local E = _ENV
local function leaf (x) return M.f(x) end
local function set (e) _ENV = e end
return function (late, way)
  local s, leaf = 0, leaf  -- (what is known of a slot outlives a set upvalue)
  for i = 1, 9 do
    s = s * 3 + M.f(i + 0.5) + leaf(i + 0.5)
    if late and i == 5 then
      if way == 1 then _ENV = other elseif way == 2 then set(other)
      elseif way == 3 then E.M = other.M elseif way == 4 then E.M.f = other.M.f end
    end
    s = s * 3 + M.f(i + 0.5) + leaf(i + 0.5)
  end
  _ENV = E
  return s
end]]
for way = 1, 4 do
  local A, B = {M = {f = floor, x = 1}, x = 1}, {M = {f = ceil, x = 1}, x = 1}
  run("env " .. way, load(src, "=env")(A, B), way)
end

-- closures of one function, called at one place
local function mk (e) local _ENV = e; return function (x) return M.f(x) + M.g(x) end end
local A = mk{M = {f = floor, g = abs, x = 1}, x = 1}
local B = mk{M = {f = ceil, g = abs, x = 1}, x = 1}
run("closures", function (late)
  local s, f = 0, A
  for i = 1, 9 do
    s = s * 3 + f(i + 0.5); if late and i % 3 == 0 then f = f == A and B or A end
    s = s * 3 + f(i + 0.5)
  end
  return s
end)

-- a store of a number, by a name, an integer or a float
M = {f = floor, g = ceil, n = 1, 1, 2, 3}
run("numbers", function (late)
  local s, m, k = 0, M, 2.0
  for i = 1, 9 do
    s = s * 3 + M.f(i + 0.5); m.n = i; m[2] = i; m[k] = i + 1
    if late and i == 6 then m.f = 7 end
    s = s * 3 + M.g(i + 0.5)
  end
  return s
end)

-- jumps to the second half
M, L = {f = floor, x = 1}, {f = ceil, x = 1}
run("jump", function (late)
  local s, m = 0, nil
  for i = 1, 9 do
    if late then m = i % 3 == 0 and L or i == 8 and 5 or nil end
    s = s * 3 + (m or M).f(i + 0.5) + (i % 2 == 0 and L or M).f(i + 0.25)
  end
  return s
end)

-- messages: which half fails
for _, v in ipairs{"nil", "5", "{}", "{f = {}}", "setmetatable({}, {__index = {f = false}})"} do
  M = {f = floor, x = 1}
  local new = load("return " .. v)()
  run(v, function (late)
    local s = 0
    for i = 1, 9 do s = s + M.f(i + 0.5); if late and i == 5 then M = new end end
    return s
  end)
end

-- a hook sees the table in the slot between the halves, then the function
M = {f = floor, x = 1}
local log = {}
local function seen ()
  for i = 1, 20 do
    local n, v = debug.getlocal(2, i)
    if not n then break end
    if v == M or v == floor then log[#log + 1] = n .. (v == M and " M" or " f") end
  end
end
run("hook", function (late)
  local s = 0
  for i = 1, 9 do
    if late and i == 5 then debug.sethook(seen, "", 1) end
    s = s + M.f(i + 0.5)
    if late and i == 6 then debug.sethook() end
  end
  return s
end)
debug.sethook()
print(table.concat(log, ","))
