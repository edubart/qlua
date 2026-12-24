-- tier 2: errors after deopts (messages, names, locals seen by handlers),
-- table element type changes, __index/__newindex, holes, upvalue types
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
-- errors raised in a region: message, names, handler sees current locals
local function errk(t, n, dv)
  local s, acc = 0, 1.5
  for i = 1, n do
    s = s + i
    acc = acc * 2
    if i == 7 then s = s + t[i] end   -- t may be nil -> error
    s = s // dv                        -- dv 0 -> error
  end
  return s, acc
end
local function handler(m)
  local vals = {}
  for k = 1, 10 do
    local name, v = debug.getlocal(2, k)
    if not name then break end
    -- '(temporary)' registers may hold dead values that depend on when the
    -- GC last cleared the stack above top: not comparable across builds
    if name == "(temporary)" then v = "?" end
    vals[#vals+1] = name .. "=" .. (type(v) == "table" and "tbl" or tostring(v))
  end
  return m .. " | " .. table.concat(vals, " ")
end
for _, args in ipairs({{{}, 10, 1}, {nil, 10, 1}, {{[7]=3}, 10, 1}, {{1,2,3,4,5,6,7,8}, 10, 0}, {{1,2,3,4,5,6,"x",8}, 10, 1}, {{1,2,3,4,5,6,{},8}, 10, 1}, {{1,2,3,4,5,6,7.5,8}, 10, 1}}) do
  for rep = 1, 3 do P(xpcall(errk, handler, args[1], args[2], args[3])) end
end
-- traceback inside handler
local function errf(a)
  local x = 0.5
  for i = 1, 20 do x = x * 1.5; if i == 15 then x = x + a.b end end
  return x
end
for rep = 1, 3 do P(xpcall(errf, function(m) return (debug.traceback(m, 1):gsub("0x%x+", "")) end, 1)) end
-- table element types change mid-loop and between entries
local function sum(t, n)
  local s = 0
  for i = 1, n do s = s + t[i] end
  return s
end
local ti = {}; for i = 1, 100 do ti[i] = i end
local tf = {}; for i = 1, 100 do tf[i] = i + 0.5 end
local tm = {}; for i = 1, 100 do tm[i] = (i % 2 == 0) and i or i + 0.25 end
local th = setmetatable({}, {__index = function(t, k) return k * 2 end}); for i = 1, 50 do th[i] = i end
for rep = 1, 3 do P(sum(ti, 100), sum(tf, 100), sum(tm, 100), sum(th, 100), sum(ti, 100), pcall(sum, {1, 2, "3", 4}, 4), pcall(sum, {1, 2, {}, 4}, 4)) end
-- stores with __newindex, holes, growth
local function fill(t, n, v)
  for i = 1, n do t[i] = v * i end
  return t
end
local log = {}
local mt = {__newindex = function(t, k, v) log[#log+1] = k; rawset(t, k, v) end}
for rep = 1, 3 do
  local a = fill(setmetatable({}, mt), 10, 2)
  local b = setmetatable({1, 2, 3, nil, 5, 6}, mt); fill(b, 8, 1.5)
  local c = {}; fill(c, 30, 3)
  P(#log, a[10], b[4], b[8], #c, c[30], math.type(b[3]))
end
-- copy loops (memory values) with barrier
local function copy(dst, src, n) for i = 1, n do dst[i] = src[i] end return dst end
for rep = 1, 3 do
  local src = {}; for i = 1, 50 do src[i] = {i} end
  local d = copy({}, src, 50); collectgarbage()
  local d2 = copy({}, {1, 2, nil, 4}, 4)
  P(d[50][1], #d, d2[3], d2[4])
end
-- upvalue type changes between entries
local uv = 1
local function useup(n) local s = 0; for i = 1, n do s = s + uv end; return s end
for rep = 1, 3 do
  uv = 1; local a = useup(10)
  uv = 2.5; local b = useup(10)
  uv = "3"; local ok, c = pcall(useup, 10)
  uv = nil; local ok2, d = pcall(useup, 10)
  P(a, b, ok, c, ok2, d)
end
-- upvalue aliasing a loop local: closure reads after the loop and between
local function alias(n)
  local x = 0
  local get = function() return x end
  local set = function(v) x = v end
  local r = {}
  for j = 1, 3 do
    for i = 1, n do x = x + i end
    r[#r+1] = get()
    set(x * 0.5)
  end
  return table.concat(r, " ") .. " " .. tostring(x)
end
for rep = 1, 3 do P(alias(10)) end
-- debug.setlocal between entries changes type of a loop-carried local
local function sl(n)
  local x = 1
  for k = 1, 3 do
    for i = 1, n do x = x + i end
    debug.setlocal(1, 2, x + 0.5)
  end
  return x
end
for rep = 1, 3 do P(sl(10)) end
print(table.concat(out, "\n"))
