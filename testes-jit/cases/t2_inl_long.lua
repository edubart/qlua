-- tier 2: a function of more than 70 instructions is inlined when it has no
-- loop.  With a 'for' or 'while' in it, it is called.  Its errors and
-- the types that change in its middle give what the interpreter gives.
-- decide: inlined: compiled 3, entries 53
local body = [[
  local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
  local r = x * x + y * y + z * z + 1
  local i = 1 / r
  local s = i * i * i
  local e = 4 * s * (s - 1) + r * 0.25 - i * 0.5
  local f = 24 * i * s * (2 * s - 1)
  x, y, z = x * f, y * f, z * f
  a.fx = a.fx + x; a.fy = a.fy + y; a.fz = a.fz + z
  b.fx = b.fx - x; b.fy = b.fy - y; b.fz = b.fz - z
  if r > k then e = e - x * y; f = f + z end
  local g = e * 0.5 + f * 0.25 + (x + y) * (y + z) * (z + x)
]]
local function make (head)
  return assert(load("return function (a, b, k)\n" .. body .. head ..
                     "\n  return g, e\nend", "=long"))()
end
local plain = make("")
local floop = make("for i = 1, 2 do g = g + i end")
local wloop = make("local n = 0; while n < 2 do n = n + 1; g = g + n end")

local function body3 (x, y, z)
  return { x = x, y = y, z = z, fx = 0, fy = 0, fz = 0 }
end
-- (a function of its own for each)
local function maker ()
  return load([[local fn, n, a, b = ...
  local g, e = 0, 0
  for i = 1, n do
    local p, q = fn(a, b, 3)
    g = g + p; e = e + q
    a.x = a.x + 0.25
  end
  return string.format("%.12g %.12g %.12g %.12g", g, e, a.fx, b.fz)]], "=run")
end
local run, run2, run3 = maker(), maker(), maker()

local other = body3(0.5, 1.0, 2.0)
print(run(plain, 200, body3(1.5, 2.5, 3.5), other))
print(run2(floop, 200, body3(1.5, 2.5, 3.5), other))
print(run3(wloop, 200, body3(1.5, 2.5, 3.5), other))
-- what the long function meets later: other types, an error in its middle
print(run(plain, 50, body3(1, 2, 3), body3(4, 5, 6)))
print(run(plain, 50, body3("1", 2.5, 3), body3(4, "5", 6)))
local a = body3(1.5, 2.5, 3.5); a.fy = nil
print(pcall(run, plain, 50, a, other))
print(a.fx, a.fy, a.fz, a.x)
