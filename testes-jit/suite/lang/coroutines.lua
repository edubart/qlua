-- Coroutines: states, values both ways, yields across every kind of C call,
-- errors, close, wrap, and programs built on them.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local co, wrap, yield, resume, status = coroutine.create, coroutine.wrap, coroutine.yield, coroutine.resume, coroutine.status
case("values", function(i)
  local c = co(function(a, ...) local n, x, y = select("#", ...), yield(a, ...); local z = yield(x, y, n); local t = table.pack(yield()); return t.n, z end)
  local r = {}
  for _, args in ipairs{{1, 2, nil, n = 3}, {"x"}, {i > 2}, {nil, nil, n = 2}, {}} do r[#r + 1] = L.show(resume(c, table.unpack(args, 1, args.n or #args))) .. " " .. status(c) end
  return table.concat(r, "|")
end)
case("status", function(i)
  local c, c2; local r = {}
  c = co(function() r[1] = status(c); c2 = co(function() r[2] = status(c); r[3] = coroutine.running() == c2; r[4] = coroutine.isyieldable(); r[5] = pcall(resume, c) and select(2, resume(c)) end); resume(c2) end)
  r[6] = status(c); r[7] = coroutine.isyieldable(c); resume(c); r[8] = status(c); local m, ismain = coroutine.running(); r[9] = ismain; r[10] = status(m)
  return table.unpack(r)
end)
case("errors", function(i)
  local c = co(function() local x = nil; return x.y end); local ok, e = resume(c); local ok2, e2 = resume(c)
  local w = wrap(function() error({code = 5}) end); local ok3, e3 = pcall(w); local ok4, e4 = pcall(w)
  local w2 = wrap(function() error "msg" end); local w3 = wrap(function() yield() end); w3(); w3()
  return ok, e, ok2, e2, e3.code, ok4, e4, select(2, pcall(w2)), select(2, pcall(w3))
end)
case("misuse", function() return select(2, pcall(resume, 1)), select(2, pcall(co, 1)), select(2, pcall(wrap)), select(2, pcall(status, {})), select(2, pcall(yield)), select(2, pcall(coroutine.close, coroutine.running())) end)
case("wrapself", function() local f; f = wrap(function() f() end); f() end)
-- yields across: pcall, xpcall, metamethods, iterators, sort (not allowed), gsub (not allowed), dofile-like loads
local mt = {}
for _, e in ipairs{"add", "sub", "mul", "div", "mod", "pow", "unm", "idiv", "band", "bor", "bxor", "shl", "shr", "bnot", "concat", "len", "eq", "lt", "le", "index", "call"} do mt["__" .. e] = function(a, b) return yield(e) end end
mt.__newindex = function(t, k, v) yield("newindex" .. tostring(v)) end
case("metamethods", function(i)
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  local w = wrap(function()
    local r = {a + b, a - 1, 2 * a, a / b, a % b, a ^ 2, -a, a // b, a & 1, 1 | a, a ~ b, a << 1, 1 >> a, ~a, a .. "x", "y" .. a .. "z", #a, a == b, a < b, a <= b, a > b, a.x, a[1], a(1), not (a ~= b)}
    a.k = "v"; a[1] = 2
    if a < b then r[#r + 1] = "less" else r[#r + 1] = "notless" end
    while a == b do r[#r + 1] = "eq" break end
    return table.concat((function() for k = 1, #r do r[k] = tostring(r[k]) end return r end)(), ",")
  end)
  local s, v, n = "", w(), 0
  while n < 40 do n = n + 1; local nv = w(v == "concat" and "c" .. n or n % 3 == 0 and n or n % 3 == 1); v = nv; if #nv > 20 then return s, nv, n end s = s .. nv .. " " end
end)
case("pcalls", function(i)
  local w = wrap(function()
    local a = {pcall(function(x) local y = yield(x + 1); if y > 3 then error("big", 0) end return y end, 1)}
    local b = {pcall(pcall, function() yield "in"; error("e2", 0) end)}
    local c = {xpcall(function() yield "x"; local t = nil; t() end, function(m) return "h:" .. m end)}
    return a[1], a[2], b[1], b[2], b[3], c[1], c[2]
  end)
  return w(), w(i % 7), w(), w()
end)
case("iterators", function(i) local s = 0 for v in wrap(function() for k in (function() local n = 0 return function() n = n + 1; yield(n * 10); if n < 4 then return n end end end)() do yield(k) end end) do s = s * 2 + v end return s end)
case("notallowed", function(i) local r = {} for _, f in ipairs{function() table.sort({3, 2, 1}, function(a, b) yield() end) end, function() ("x"):gsub("x", function() yield() end) end, function() load(function() yield() end) end, function() tostring(setmetatable({}, {__tostring = function() yield() end})) end} do r[#r + 1] = select(2, resume(co(f))) end return table.unpack(r) end)
case("close", function(i)
  local c = co(function() yield() end); local r = {coroutine.close(c), status(c)}; resume(c)
  local c2 = co(function() error("x", 0) end); resume(c2); r[3], r[4] = coroutine.close(c2); local c3 = co(function() yield() end) resume(c3); r[5] = coroutine.close(c3); r[6] = select(2, resume(c3))
  local c4; c4 = co(function() local a <close> = setmetatable({}, {__close = function() yield "never" end}); coroutine.close(coroutine.running()); return 1 end); r[7], r[8] = resume(c4); r[9] = status(c4)
  return table.unpack(r)
end)
-- generators, pipelines, schedulers, permutations, tree walks
local function gen(n) return wrap(function() for k = 1, n do yield(k) end end) end
local function filter(pr, g) return wrap(function() for v in g do if pr(v) then yield(v) end end end) end
local function map(f, g) return wrap(function() for v in g do yield(f(v)) end end) end
case("pipeline", function(i) local s = 0 for v in map(function(v) return v * v / 2 end, filter(function(v) return v % 3 ~= 0 end, gen(40))) do s = s + v end return s end)
case("sieve", function(i) local g, t = wrap(function() for k = 2, 60 do yield(k) end end), {} while true do local q = g(); if not q then break end t[#t + 1] = q; local h = g; g = filter(function(v) return v % q ~= 0 end, h) end return table.concat(t, " ") end)
local function permgen(a, n) n = n or #a; if n <= 1 then yield(a) else for k = 1, n do a[n], a[k] = a[k], a[n]; permgen(a, n - 1); a[n], a[k] = a[k], a[n] end end end
case("perms", function(i) local n, h = 0, 0 for a in wrap(function() permgen{1, 2, 3, 4, 5} end) do n = n + 1; h = (h * 5 + a[1] * a[3] - a[5]) % 10007 end return n, h end)
case("scheduler", function(i)
  local q, log, time = {}, {}, 0
  local function spawn(name, f) q[#q + 1] = {name = name, wake = 0, co = co(f)} end
  local box = {}
  spawn("a", function() for k = 1, 5 do yield(2); box[#box + 1] = "a" .. k end end)
  spawn("b", function() for k = 1, 4 do yield(3); box[#box + 1] = "b" .. k; if k == 3 then error "b fails" end end end)
  spawn("c", function() local got = 0 while got < 6 do yield(1); while #box > 0 do log[#log + 1] = table.remove(box, 1); got = got + 1 end end return "c done" end)
  while #q > 0 and time < 100 do
    time = time + 1
    for k = #q, 1, -1 do local t = q[k]; if t.wake <= time then local ok, r = resume(t.co); if status(t.co) == "dead" then log[#log + 1] = t.name .. "!" .. tostring(r); table.remove(q, k) else t.wake = time + r end end end
  end
  return time, table.concat(log, " ")
end)
-- many coroutines alive, deep nesting, recursion inside, garbage
case("many", function(i) local cs, s = {}, 0 for k = 1, 100 do cs[k] = wrap(function(a) while true do a = a + yield(a * k) end end); s = s + cs[k](1) end for r = 1, 3 do for k = 1, 100 do s = s + cs[k](r) end end return s end)
local function nest(n) if n == 0 then return 0 end return 1 + wrap(nest)(n - 1) end
p(nest(150)); try(nest, 1000)
print((L.strip(select(2, pcall(function() local function deep() local w = wrap(deep) return w() + 1 end return deep() end))):gsub("[%w_.]+:%d+: ", "")))
case("deepin", function(i) local function r(n) if n == 0 then yield "bottom" return 1 end return r(n - 1) + 1 end local w = wrap(r); return w(500), w() end)
case("gc", function(i) if i % 10 ~= 0 then return true end local t = setmetatable({}, {__mode = "v"}) for k = 1, 50 do local c = co(function() local x = {}; yield(x) end); resume(c); t[k] = c end collectgarbage(); local n = 0 for _ in pairs(t) do n = n + 1 end return true, n end)
case("upvals", function(i) local x = 0; local w = wrap(function() for k = 1, 5 do x = x + k; yield() end end) for k = 1, 4 do w(); x = x * 2 end return x end)
