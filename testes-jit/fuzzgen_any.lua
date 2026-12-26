-- programs whose variables, fields and items have any type.  lua gen.lua SEED
local seed = tonumber(arg[1]); math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local out, ind = {}, 1
local function p(s) out[#out + 1] = ("  "):rep(ind) .. s end
local vars = {"a", "b", "c", "d"}
local V = function() return pick(vars) end
local names = {"nil", "boolean", "number", "string", "table", "function", "userdata", "thread"}
local consts = {"nil", "true", "false", "1", "2.5", "'x'", "'yy'", "0", "0.0", "''", "LONG", "3"}
local lits = {"nil", "true", "false", "i", "i * 0.5", "'x'", "'yy'", "KT", "KF", "print", "KC", "KU", "LONG", "2", "2.5", "{i}", "''..i%7"}
local function src()
  return pick{"arr[i % N + 1]", "arr[(i * 3) % N + 1]", V(), V(), "o.f", "o.g", "o.h", "os[i % 5 + 1].f", "os[i % 3 + 1].g",
    pick(lits), "id(" .. V() .. ")", "sel(i % 3 == 0, " .. V() .. ", " .. V() .. ")", "up", "map[i % 6]", "map[" .. V() .. " or 1]", "os[i % 5 + 1]:get()",
    "(" .. V() .. " or " .. V() .. ")", "(" .. V() .. " and " .. V() .. ")", "(select(2, i, " .. V() .. "))", "arr[1]", "arr[2]"}
end
local function cond()
  local v = V()
  return pick{v, "not " .. v, v .. " == " .. pick(consts), v .. " ~= " .. pick(consts), v .. " == " .. V(),
    ("type(%s) == '%s'"):format(v, pick(names)), ("type(%s) ~= '%s'"):format(v, pick(names)),
    ("i %% %d == 0"):format(R(2, 7)), ("math.type(%s) == 'integer'"):format(v), "o.f == " .. v, ("i > %d"):format(R(60))}
end
local stat
local depth = 0
local function block(n) ind = ind + 1; depth = depth + 1; for _ = 1, n do stat() end; ind = ind - 1; depth = depth - 1 end
function stat()
  local k = R(24)
  if k <= 6 then p(V() .. " = " .. src())
  elseif k == 7 then p(("%s, %s = %s, %s"):format(V(), V(), V(), V()))
  elseif k == 8 then p(("a, b, c = b, c, a"))
  elseif k <= 10 then p(pick{"o.f", "o.g", "o.h", "os[i % 5 + 1].f", "arr[i % N + 1]", "arr[1]", "map[i % 6]", "up"} .. " = " .. src())
  elseif k <= 14 and depth < 3 then
    p("if " .. cond() .. " then"); block(R(2)); if R(2) == 1 then p("else"); block(R(2)) end; p("end")
  elseif k == 15 then p("add(" .. V() .. ")")
  elseif k == 16 then local v = V(); p(("if type(%s) == 'number' then s = s + %s end"):format(v, v))
  elseif k == 17 then local v = V(); p(("if type(%s) == 'table' then s = s + #%s elseif type(%s) == 'string' then s = s + #%s * 3 elseif %s then s = s + 7 end"):format(v, v, v, v, v))
  elseif k == 18 then p(("local t = {%s, %s, %s}; %s = t[%d]"):format(V(), V(), V(), V(), R(3)))
  elseif k == 19 then p(("local t = {f = %s, g = %s, h = i}; %s = t.f; add(t.g)"):format(V(), V(), V()))
  elseif k == 20 then p(("o = {f = %s, g = %s, h = %s}"):format(V(), src(), V()))
  elseif k == 21 then p(("os[i %% 5 + 1] = setmetatable({f = %s, g = %s}, C)"):format(V(), V()))
  elseif k == 22 and depth < 2 then p(("for j = 1, %d do"):format(R(4))); block(R(3)); p("end")
  elseif k == 23 then p(("tn = type(%s); if tn == '%s' then s = s + 1 elseif tn == '%s' then s = s + 2 end; cnt[tn] = (cnt[tn] or 0) + 1"):format(V(), pick(names), pick(names)))
  else p(("local x <const> = %s; %s = %s; add(x)"):format(V(), V(), src())) end
end
out[#out + 1] = [[
local LONG = ("long"):rep(20)
local KT, KF, KC, KU = {1, 2, 3}, function() end, coroutine.create(print), io.stdout
local C = {}; C.__index = C; function C.get(o) return o.f end
local cnt, s, up, h = {}, 0, nil, 0
local ord = {["nil"]=1, boolean=2, number=3, string=4, table=5, ["function"]=6, userdata=7, thread=8}
local function show(v)
  local t = math.type(v) or type(v)
  if t == "table" then return "t" .. #v .. type(v.f) end
  if t == "function" then return v == print and "print" or v == KF and "KF" or "?" end
  if t == "thread" or t == "userdata" then return t end
  return t:sub(1, 1) .. tostring(v)
end
local function add(v)
  if v == nil then h = h * 3 + 1 elseif v == true then h = h * 3 + 2 elseif v == false then h = h * 3 + 5
  elseif type(v) == "string" then h = h * 5 + #v elseif math.type(v) == "integer" then h = h * 7 + v
  elseif type(v) == "number" then h = h * 7 + v * 4 // 1 | 0 else h = h * 11 + ord[type(v)] end
  h = h & 0xffffffffff
end
local function id(x) return x end
local function sel(k, x, y) if k then return x end return y end
local arr = {1, 2.5, "x", KT, false, true, KF, print, "yy", LONG, KU, KC, 7, "", 0.0}
local N = #arr
local map = {[0] = 1, "x", 2.5, KT, false}
local os = {}
for i = 1, 5 do os[i] = setmetatable({f = arr[i], g = arr[(i * 4) % N + 1], h = i}, C) end
local function run(n, a, b, c, d)
  local o, tn = {f = a, g = b, h = c}
  for i = 1, n do]]
ind = 2
for _ = 1, R(3, 9) do stat() end
out[#out + 1] = [[
    if i % 16 == 0 then add(a); add(b); add(c); add(d); add(o.f); add(o.g); add(up); up = nil end
  end
  io.write(n, " ", show(a), " ", show(b), " ", show(c), " ", show(d), " ", show(o.f), " ", s, " ", h, "\n")
end
local function try(...) local ok, e = pcall(run, ...) if not ok then print((tostring(e):gsub("%f[%w]0[x0]%x%x%x%x+", ""))) end end
for k = 1, 6 do try(30 * k, arr[k], arr[k + 3], k, nil) end
collectgarbage()
for k = 1, 6 do try(200, arr[k + 5], nil, arr[k], k * 1.5) end
for _, k in ipairs{"nil", "boolean", "number", "string", "table", "function"} do io.write(k, "=", cnt[k] or 0, " ") end print()
for i = 1, N do io.write(show(arr[i]), " ") end print()]]
print(table.concat(out, "\n"))
