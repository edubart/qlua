-- regions: upvalues of the running closure joined (debug.upvaluejoin) to
-- locals of its own frame, which the region keeps in registers: reads and
-- writes of integers, floats, tables and any value must see the alias (the
-- TM_INFRAME guards of ljit_s_tm.c).  Each function is hot before the join.
local function str(v)
  if type(v) == "table" then return "T" .. v.id end
  return math.type(v) == "float" and string.format("%.17g", v) or tostring(v)
end
local function P(name, ...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = str(t[i]) end
  print(name, table.concat(t, " "))
end
local arr = {}
for i = 1, 200 do arr[i] = {id = i, x = i * 2, y = i * 0.5} end

local src = {
  -- reads: the local changes, the upvalue is read
  geti = {0, 0, [[
    for i = 1, n do
      v = v + i; v = v & 0xffff; w = w * 3; w = w ~ v; w = w & 0xfffff
      w = w + U; v = v + 1; w = w + v
    end]]},
  getf = {0.5, 0.5, [[
    for i = 1, n do
      v = v * 0.5; v = v + 1.25; w = w * 0.25; w = w + v
      w = w + U; v = v + 1.0; w = w - v
    end]]},
  gett = {arr[1], 0, [[
    for i = 1, n do
      v = arr[i]; w = w + v.x; w = w * 3 & 0xffff
      local q = U; w = w + q.x; w = w + v.x
    end]]},
  getany = {"s", 1, [[
    local L = {}
    v = 5
    for i = 1, n do
      v = v + i; v = v & 0xffff; w = w + v; w = w * 3 & 0xfffff
      L[1] = U; v = v + 1; w = w + v
      if L[1] == v - 1 then w = w ~ 1 end
    end]]},
  -- writes: the upvalue changes, the local is read
  seti = {0, 0, [[
    for i = 1, n do
      w = w * 3; w = w + v; w = w & 0xffff
      U = w; w = w + v; v = v + 1; w = w ~ v
    end]]},
  setf = {0.5, 0.5, [[
    for i = 1, n do
      w = w * 0.5; w = w + v; w = w - 0.25
      U = w; w = w + v; v = v + 1.0; w = w * 0.5 + v
    end]]},
  sett = {arr[1], 0, [[
    for i = 1, n do
      w = w + v.x; w = w * 3 & 0xffff
      U = arr[i]; w = w + v.x; w = w + v.id
    end]]},
  -- a copy of the upvalue that is used late, over a write of the local
  copy = {0, 0, [[
    for i = 1, n do
      local q = U
      v = v + i; v = v & 0xffff; w = w + v; w = w * 3 & 0xfffff
      w = w + q; v = v + 1
      U2 = U; w = w + U2
    end]]},
}
local names = {}
for k in pairs(src) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  local v0, w0, body = src[k][1], src[k][2], src[k][3]
  local f = load([[
    local arr, U, U2 = ...
    return function(n, v, w, join, f)
      local function cap() return v end
      if join then join(f, cap) end
]] .. body .. [[

      return v, w, U, cap()
    end, function(x) U = x end]])
  local fn, reset = f(arr, v0, v0)
  local function join(g, cap)
    for i = 1, 10 do
      if debug.getupvalue(g, i) == "U" then debug.upvaluejoin(g, i, cap, 1) end
    end
  end
  for r = 1, 4 do reset(v0) P(k, fn(150, v0, w0)) end
  for r = 1, 3 do P(k .. ".joined", fn(150, v0, w0, join, fn)) end
end
