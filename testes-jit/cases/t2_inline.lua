-- tier 2: inlined calls of small Lua leaf functions (spectralnorm's A):
-- callee identity changes between calls and mid-run, argument types
-- change, results int/float, temporaries seen by error handlers, Protos
-- freed and reloaded, callees with frames above the caller's
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end

local function A(i, j)
  local ij = i + j - 1
  return 1.0 / (ij * (ij - 1) * 0.5 + i)
end
local function ia(i, j) return i * 3 + j // 2 - (j % 7) end
local function sh(i, j) return (i << 3) ~ (j >> 1) & 0xff | (j << 62) end
local function id(x) return x end
local function wr(x, y) x = x + 1; y = y * 2; return x - y end
local function big(x)  -- frame larger than the caller's
  local a, b, c, d, e, f = x + 1, x + 2, x + 3, x + 4, x + 5, x + 6
  local g = a * b - c * d + e * f
  return g / 3
end
local function fl(x, y) return -x / y end
local function B(i, j) return 2.0 / (i + j) end  -- same types as A
local function k(x) return math.maxinteger + x end

local F = A
local function sum(x, n, m)
  local a = 0
  for j = 1, n do
    a = a + x[j] * F(m, j)
  end
  return a
end
local ti, tf = {}, {}
for i = 1, 200 do ti[i] = i; tf[i] = i * 0.5 end
for rep = 1, 3 do
  F = A;  P(sum(tf, 200, 3), sum(tf, 200, 3)); F = B; P(sum(tf, 200, 3)); F = A; P(sum(tf, 200, 3))
  F = A;  P(sum(ti, 200, 3), sum(tf, 200, 3), sum(tf, 200, 2.5))
  F = ia; P(sum(ti, 200, 3), sum(tf, 200, -7))
  F = sh; P(sum(ti, 200, 5), pcall(sum, ti, 200, 2.5))
  F = id; P(sum(ti, 200, 1))
  F = wr; P(sum(ti, 200, 4), sum(tf, 200, 4.25))
  F = big; P(sum(ti, 200, 4), sum(tf, 200, 1))
  F = fl; P(sum(ti, 200, 4), sum(tf, 200, 0))
  F = k;  P(sum(ti, 200, 4))
  F = math.abs; P(sum(ti, 200, -2))
  F = setmetatable({}, {__call = function(_, a, b) return a + b end}); P(sum(ti, 200, 1))
  F = "x"; P(pcall(sum, ti, 200, 1))
end

-- the callee changes in the middle of a loop (through the array)
local G = A
local function sum2(x, n, m)
  local a = 0
  for j = 1, n do
    a = a + G(m, j)
    if x[j] == 0 then G = ia end
  end
  return a
end
local tz = {}; for i = 1, 100 do tz[i] = (i == 60) and 0 or 1 end
for rep = 1, 3 do G = A; P(sum2(tz, 100, 2)); G = ia; P(sum2(tz, 100, 2)) end

-- callee passed as an argument (local not written in the loop)
local function sum3(f, n, m)
  local a = 0
  for j = 1, n do a = a + f(j, m) end
  return a
end
for rep = 1, 3 do P(sum3(A, 100, 2), sum3(ia, 100, 3), sum3(fl, 100, 0.5), sum3(id, 100, 1)) end

-- an error after inlined calls: the handler sees locals and temporaries
local function errs(x, n)
  local a = 0
  for j = 1, n do
    a = a + A(j, 2) + x[j]
  end
  return a
end
local function handler(m)
  local vals = {}
  for k = 1, 30 do
    local name, v = debug.getlocal(2, k)
    if not name then break end
    -- (temporaries that nobody reads may be older, unless there are no names)
    if name ~= "(temporary)" or debug.getinfo(2, "l").currentline < 0 then
      vals[#vals+1] = name .. "=" .. (type(v) == "table" and "tbl" or tostring(v))
    end
  end
  return m .. " | " .. table.concat(vals, " ")
end
local te = {}; for i = 1, 100 do te[i] = (i == 77) and {} or i end
for rep = 1, 3 do P(xpcall(errs, handler, te, 100)) end

-- Protos loaded, called hot, collected and loaded again
for rep = 1, 6 do
  local f = load("local a, b = ... return a * " .. rep .. " + b / 2")
  P(sum3(f, 300, rep))
  f = nil
  collectgarbage()
end

-- argument types change mid-loop (int -> float element)
local function sum4(x, n)
  local a = 0
  for j = 1, n do
    local v = x[j]
    a = a + A(v, j)
  end
  return a
end
local tm = {}; for i = 1, 100 do tm[i] = i end
for rep = 1, 3 do P(sum4(tm, 100)); tm[50] = 50.5; P(sum4(tm, 100)); tm[50] = 50 end

for _, l in ipairs(out) do print(l) end
