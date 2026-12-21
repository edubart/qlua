-- type / select intrinsics (ljit_s_intr.c, CALL__itype, CALL__isel,
-- CALL__isel0): every argument class, fixed and variable argument counts,
-- fallbacks (coercions, floats, errors, no arguments, other callees named
-- 'type'/'select', hooks).  Every result is printed.  The GC point of
-- 'type' is covered by call_intr_type_gcpoint.lua.
local case = dofile((arg and arg[0] or ""):match("^(.-)[^/]*$") .. "_harness.lua")
local function show (ok, ...)
  local r = {tostring(ok), tostring(select("#", ...))}
  for i = 1, select("#", ...) do
    local v = (select(i, ...))
    r[#r + 1] = tostring(math.type(v)) .. ":" .. type(v) .. ":" .. tostring(v)
  end
  return table.concat(r, "/")
end
local V = {nil, true, false, 0, 1, -1, 2.5, 0/0, "", "#", "#x", "x", "2",
           "-1", {}, print, show, coroutine.create(print), io.stdout,
           math.maxinteger, math.mininteger, 2.0, -2.0}
local NV = 23
case("type", function (it)
  local out = {}
  for i = 1, NV do
    local v = V[i]
    local r = type(v)  -- global 'type'
    out[#out + 1] = r .. ":" .. tostring(math.type(r))
  end
  out[#out + 1] = show(pcall(function () local r = type(); return r end))
  return table.concat(out, ",")
end)
local mytype = type
case("type-local-and-other", function (it)
  local out = {}
  for i = 1, NV do out[#out + 1] = mytype(V[i]) end
  local type = function (x) return "mine" end   -- not luaB_type
  for i = 1, 3 do out[#out + 1] = type(V[i]) end
  local t = {type = tostring}
  for i = 4, 6 do out[#out + 1] = t.type(V[i]) end
  return table.concat(out, ",")
end)
local function sel0 (...) local r = (select(...)); return r end
-- with no arguments the register above the callee holds a stale '#'
local function selnone (...)
  do local a, b, c = "#", "#", "#" end
  local r = (select(...)); return r
end
local function selhash (...) local r = select("#", ...); return r end
local function seln (n, ...) local r = (select(n, ...)); return r end
case("select-varargs", function (it)
  local out = {}
  for i = 1, NV do
    local n = V[i]
    out[#out + 1] = show(pcall(seln, n))
    out[#out + 1] = show(pcall(seln, n, "a"))
    out[#out + 1] = show(pcall(seln, n, "a", nil, "c"))
    out[#out + 1] = show(pcall(sel0, n, 10, 20))
  end
  for n = -5, 5 do
    out[#out + 1] = show(pcall(seln, n, "a", "b", "c"))
    out[#out + 1] = show(pcall(seln, n))
  end
  out[#out + 1] = show(pcall(selhash))
  out[#out + 1] = show(pcall(selhash, nil, nil))
  -- no arguments at all
  out[#out + 1] = show(pcall(selnone))
  out[#out + 1] = show(pcall(selnone, "#"))
  out[#out + 1] = show(pcall(sel0))
  out[#out + 1] = show(pcall(sel0, 3, 1))
  out[#out + 1] = show(pcall(sel0))
  return table.concat(out, ",")
end)
case("select-fixed", function (it)
  local out = {}
  for i = 1, NV do
    local n = V[i]
    out[#out + 1] = show(pcall(function () local r = select(n, "a", "b", "c"); return r end))
    out[#out + 1] = show(pcall(function () local r = select(n); return r end))
    out[#out + 1] = show(pcall(function () local r = (select(n, nil)); return r end))
  end
  out[#out + 1] = show(pcall(function () local r = select("#", 1, nil, 3); return r end))
  out[#out + 1] = show(pcall(function () local r = select(-3, 1, 2, 3); return r end))
  out[#out + 1] = show(pcall(function () local r = select(-4, 1, 2, 3); return r end))
  local select = function (n, ...) return "mine" end  -- not luaB_select
  out[#out + 1] = show(pcall(function () local r = select("#", 1); return r end))
  return table.concat(out, ",")
end)
case("type-select-hook", function (it)
  local n = 0
  debug.sethook(function (ev) n = n + 1 end, "c")
  local a = type(1)
  local b = select("#", 1, 2)
  local c = (select(2, 1, 2))
  local d = selhash(1, 2, 3)
  debug.sethook()
  return n, a, b, c, d
end)
