-- what debug.getinfo says inside a metamethod about it and its caller
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make = M.hot, M.forms, M.make
local getinfo = debug.getinfo

local function line (level, f)
  local i = getinfo(level + 1, "nSltuf")
  if not i then return "none" end
  return table.concat({tostring(i.name), i.namewhat, i.what, i.short_src,
    i.currentline, i.linedefined, tostring(i.istailcall), i.extraargs,
    i.nparams, tostring(i.isvararg), i.nups, tostring(i.func == f)}, "/")
end

for _, form in ipairs(forms) do
  local mt, s = {}, nil
  local function mm (a, b)
    s = line(1, mm) .. " | " .. line(2, mm) .. " | " .. line(3, mm)
    return form.name == "selfkey" and type or 1
  end
  -- a tail call has no name and hides the metamethod
  local function tail (a, b) return mm(a, b) end
  local function vararg (...) return (mm(...)) end
  -- a function called by the metamethod sees both
  local function mid (a, b) s = line(1) .. " | " .. line(2, mt[form.ev]) .. " | " .. line(3)
    return form.name == "selfkey" and type or 1 end
  local function outer (a, b) local r = mid(a, b); return r end
  local o = setmetatable({}, mt)
  local f = make(form, o, setmetatable({}, mt))
  for n, g in ipairs{mm, tail, vararg, outer} do
    mt[form.ev] = g
    hot(form.name .. "." .. n, function () f(5); return s end, 12)
  end
end

-- several operations in one line and over lines: currentline of the caller
local lines
local mt = {}
local function rec () lines[#lines + 1] = getinfo(2, "l").currentline; return setmetatable({}, mt) end
for _, e in ipairs{"add", "mul", "index", "unm", "concat", "call"} do mt["__" .. e] = rec end
mt.__lt = function () lines[#lines + 1] = getinfo(2, "l").currentline; return true end
local base = getinfo(1, "l").currentline
local function multi (o)
  local r
  for i = 1, 4 do
    r = o
      + o *
      o.x
    r = o.a.b
      .c
    r = -o ..
      o .. "x"
    r = o(1,
      2)
    if o
      < o then r = o + 1 end
  end
end
local o = setmetatable({}, mt)
hot("lines", function ()
  lines = {}
  multi(o)
  for i = 1, #lines do lines[i] = lines[i] - base end
  return table.concat(lines, ",")
end)

-- levels: how many frames there are, and tracebacks taken inside
local tb
local T = setmetatable({}, {__index = function (t, k)
    local n = 1
    while getinfo(n, "l") do n = n + 1 end
    tb = debug.traceback(k .. n, k == "one" and 1 or 2)
    return n
  end})
local function levels (t) local s = 0 for i = 1, 6 do s = s + t.one + t.two end return s end
hot("levels", function () local s = levels(T); return s, tb end)

-- 'isyieldable' and 'running' inside
local Y = setmetatable({}, {__add = function () return tostring(coroutine.isyieldable()) end,
  __lt = function (a, b) s = tostring(coroutine.isyieldable()); return false end})
local function yieldable () local r for i = 1, 6 do r = Y + 1; local _ = Y < Y end return r, s end
hot("isyieldable main", yieldable)
hot("isyieldable co", function () return coroutine.wrap(yieldable)() end)
hot("isyieldable sort", function () s = nil; table.sort{Y, Y, Y}; return s end)
hot("isyieldable co sort", function ()
  return coroutine.wrap(function () s = nil; table.sort{Y, Y, Y}; return s end)() end)
