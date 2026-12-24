-- testes-jit/fuzzgen_coro.lua SEED [NSTMTS]: random nests of functions, loops,
-- pcall/xpcall, coroutines, to-be-closed variables, closures over open
-- upvalues and errors.  Every event is printed with an order number, so that
-- a difference in order, value or message shows.  What happens (a yield, an
-- error, a break, what a __close does) is drawn at run time from a generator
-- seeded per iteration: the paths change after the code was compiled.
-- NSTMTS: about how many statements a program has; CORO_ITERS (environment
-- of the program): iterations of its main loop.  Under corohost.c, which adds
-- the C API, CORO_FAIL=1 makes a request for memory fail in each iteration.
-- By seed: % 3 == 1 more plain arithmetic in loops (regions), % 5 == 2 deep
-- stacks and stack overflows, % 7 == 3 full collections (stacks shrink),
-- % 4 == 1 debug.setlocal on frames of suspended coroutines.
local seed, nst = tonumber(arg[1]) or 1, tonumber(arg[2]) or 40
math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local out, ind = {}, 0
local function w(...) out[#out + 1] = ("  "):rep(ind) .. string.format(...) end
local NUMERIC, DEEP, GC = seed % 3 == 1, seed % 5 == 2, seed % 7 == 3

out[1] = [==[
local create, resume, status, wrap, close, running, isyieldable =
  coroutine.create, coroutine.resume, coroutine.status, coroutine.wrap,
  coroutine.close, coroutine.running, coroutine.isyieldable
local yield = coroutine.yield
local pack, unpack, select, pcall, xpcall, error = table.pack, table.unpack, select, pcall, xpcall, error
local setmetatable, type, tostring = setmetatable, type, tostring
local traceback = debug.traceback
-- (stock's OP_NEWTABLE does not save the pc: the line of a failed request in a
-- traceback is that of an instruction before it)
if os.getenv("CORO_FAIL") then traceback = function() return "tb" end end
local fuel, seq, rs, it = 0, 0, 1, 0
local LF, CO = {}, {}      -- closures and coroutines of this iteration
local function str(v)
  local t = math.type(v) or type(v)
  if t == "float" then return string.format("%.14g", v)
  elseif t == "string" then
    if #v > 700 then v = v:sub(1, 300) .. "<...>" .. v:sub(-300) end
    return (v:gsub("0x%x+", "ADDR"):gsub("\n%s*", "|"))
  elseif t == "table" then return "T:" .. tostring(rawget(v, "name"))
  elseif t == "function" or t == "thread" or t == "userdata" then return t
  else return tostring(v) end
end
local function ev(...)
  local n = select("#", ...)
  local t = {}
  for i = 1, n do t[i] = str((select(i, ...))) end
  seq = seq + 1; fuel = fuel - 1
  io.write(it, ".", seq, " ", table.concat(t, " "), "\n")
end
local function rnd(n)
  rs = (rs * 1103515245 + 12345) & 0x7fffffff
  return (rs >> 12) % n
end
-- yields where it may (or now and then where it may not)
local function Y(...)
  if isyieldable() or rnd(12) == 0 then return yield(...) end
  return ...
end
-- raise something
local function raise(k)
  k = k or rnd(9)
  if k == 0 then error("e0")
  elseif k == 1 then error("e1", 2)
  elseif k == 2 then error({name = "E" .. seq})
  elseif k == 3 then error(nil)
  elseif k == 4 then error(raise)
  elseif k == 5 then local x; x.y = 1
  elseif k == 6 then return k + {}
  elseif k == 7 then error(seq * 0.5)
  else error() end
end
local M, M2, Cmt
-- metamethods and __close: log, then maybe yield, raise or call something
local depth = 0
local function act(what, k)
  ev(what, k, isyieldable())
  if k == 0 then return Y(what, 1)
  elseif k == 1 then return raise()
  elseif k == 2 then local a = Y(what); Y(a); return raise()
  elseif k == 3 and depth < 3 then
    depth = depth + 1
    local c <close> = setmetatable({name = "n" .. seq}, Cmt)
    depth = depth - 1
    return Y(what)
  elseif k == 4 then
    local co = wrap(function(a) local r = yield(a); return r end)
    return co(what), co(2)
  elseif k == 5 then
    return pcall(raise)
  elseif k == 6 then return select("#", unpack({}, 1, 60 + rnd(3) * 90))
  end
end
Cmt = {__close = function(o, e)
  ev("close", o, e); act("in", rnd(14)); ev("closed", o)
  return 1, 2, 3
end}
-- (the first upvalue of a closure in LF is never a function or _ENV: the
-- programs join and assign them)
local function C(name)
  local k = rnd(40)
  if k == 0 then return nil elseif k == 1 then return false
  elseif k == 2 then return {name = name}  -- "non-closable value"
  elseif k == 3 then   -- loses its metamethod before it is closed
    local o = setmetatable({name = name}, {__close = Cmt.__close})
    LF[#LF + 1] = function() local q = o; getmetatable(q).__close = nil; return 0 end
    return o
  end
  return setmetatable({name = name .. ":" .. seq}, Cmt)
end
local function mm(name, res) return function(a, b)
  act(name, rnd(24)); return res end end
M = setmetatable({name = "M"}, {__add = mm("add", 3), __sub = mm("sub", 1.5),
  __index = mm("index", 7), __newindex = mm("newindex"), __lt = mm("lt", true),
  __le = mm("le", false), __eq = mm("eq", 1), __concat = mm("concat", "s"),
  __len = mm("len", 4), __unm = mm("unm", 5), __call = mm("call", 6)})
M2 = setmetatable({name = "M2"}, getmetatable(M))
-- message handlers
local H = {
  function(e) ev("H1", e); return traceback(type(e) == "string" and e or "?") end,
  function(e) ev("H2", e); if rnd(3) > 0 then raise() end return e end,
  function(e) local c <close> = C("hc"); return {name = "H3"} end,
  function(e) local c = wrap(function(x) x = yield(x); return x end); c(1); return c(e) end,
  function(e) return Y(e) end,
  function(e) return e, 1 end,
  traceback,
}
local function deep(n, ...)
  if n <= 0 then return Y(n), ... end
  if n % 16 == 0 then
    local c <close> = C("d" .. n)
    return deep(n - 1, n, ...)
  end
  local a, b = deep(n - 1, ...)
  return a, b
end
local function rdeep(n) if n <= 0 then return raise() end return 1 + rdeep(n - 1) end
-- iterators for generic loops
local function iter(n)
  local i = 0
  return function(s, c)
    i = i + 1
    local k = rnd(16)
    if k == 0 then Y("it", i) elseif k == 1 and rnd(3) == 0 then raise() end
    if i <= n then return i, i * 0.5 end
  end, n, 0, rnd(4) > 0 and C("itc") or nil
end
local function lf1(a, b) return a * b + 1 end
local function lf2(a, b) if a > b then return a - b end return b, a end
local function lf3(t, i) t[i] = (t[i] or 0) + i; return t[i] end
local function lf4(a) return function(d) a = a + d; return a end end
local function lf5(a) return a.x.y end
local A = {1, 2, 3, 4, 5, 6, 7, 8}
local SETL = false     -- (set by seed, below)
-- changes a local variable of a frame of the suspended coroutine 'co'
local function setl(co)
  local lv = rnd(4)
  local ar = debug.getinfo(co, lv, "S")
  if not ar or ar.what == "C" then return end
  -- the variables of a frame that runs a __close may be under the frame of
  -- that method (stock Lua crashes when they change)
  local up = lv > 0 and debug.getinfo(co, lv - 1, "n")
  if up and up.name == "close" then return end
  local n, k = 0, 0
  while debug.getlocal(co, lv, n + 1) do n = n + 1 end
  if n == 0 then return end
  k = rnd(n) + 1
  local name, v = debug.getlocal(co, lv, k)
  local new = rnd(5)
  new = new == 0 and 2.5 or new == 1 and "7" or new == 2 and 3 or new == 3 and -1.0 or nil
  -- the state of a numeric loop, of which the loop variable is a part, must
  -- keep its type (stock Lua crashes otherwise)
  if name:find("^[(ijq]") and (math.type(v) ~= math.type(new) or new == nil or name:find("temp")) then return end
  ev("setl", debug.setlocal(co, lv, k, new), v, new)
end
local function drive(co, n, x)
  for q = 1, n do
    if SETL and rnd(4) == 0 then setl(co) end
    local r = pack(resume(co, x, q))
    ev("res", status(co), unpack(r, 1, r.n))
    if status(co) == "dead" then break end
    if fuel <= 0 then break end
    x = r[2]; if math.type(x) ~= "integer" then x = q end
    if q % 5 == 3 then x = x + 0.0 elseif q % 11 == 7 then x = nil end
  end
end
-- the C API around compiled frames (corohost.c); without that host these
-- are Lua functions
local K = capi or {
  callk = function(f, ...) return f(...) end, pcallk = pcall,
  yieldk = function(n, ...) local a = yield(...); for i = 1, n do a = yield(i) end return a end,
  tbc = function(o, f, ...) local c <close> = o; return f(...) end,
  closeslot = function(o, f, ...) local r do local c <close> = o; r = pack(f(...)) end return unpack(r, 1, r.n) end,
  resume = resume, close = close,
  reuse = function(c, f, ...) return close(c), resume(create(f), ...) end,
  hook = function() end}
function HOOK()
  ev("hook", status(running()), isyieldable())
  local c = CO[#CO]; if c then ev("hres", resume(c, 5)) end
  if rnd(4) == 0 then raise() end
end
local F = {}
]==]

local uid = 0
local function new(p) uid = uid + 1; return p .. uid end

-- ctx: vars (integers), fl (floats), loop (may break), cont (label), fn
-- (index of the function being written), va (has varargs)
local block
local function sub(ctx, t)
  local c = {}
  for k, v in pairs(ctx) do c[k] = v end
  c.vars = table.move(ctx.vars, 1, #ctx.vars, 1, {})
  c.fl = table.move(ctx.fl, 1, #ctx.fl, 1, {})
  c.ro = table.move(ctx.ro, 1, #ctx.ro, 1, {})
  c.lfn = table.move(ctx.lfn, 1, #ctx.lfn, 1, {})
  for k, v in pairs(t or {}) do c[k] = v end
  return c
end
-- a function body starts a new scope for break/goto
local function fsub(ctx, t)
  local c = sub(ctx, {loop = false, cont = false, va = false})
  for k, v in pairs(t or {}) do c[k] = v end
  return c
end
local function iv(ctx)     -- an integer variable to read
  if #ctx.ro > 0 and R(2) == 1 then return pick(ctx.ro) end
  return pick(ctx.vars)
end
local function vals(ctx)
  local t = {}
  for i = 1, R(0, 3) do t[i] = R(4) == 1 and pick(ctx.fl) or iv(ctx) end
  if R(12) == 1 then t[#t + 1] = "nil" end
  if ctx.va and R(5) == 1 then t[#t + 1] = "..." end
  return table.concat(t, ", ")
end
local function cond(n) return ("rnd(%d) == 0"):format(n or R(3, 9)) end
local function callee(ctx)
  if ctx.fn > 1 and R(4) > 1 then return "F[" .. R(ctx.fn - 1) .. "]" end
  return pick{"act", "Y", "raise", "deep", "lf1", "lf5", "M", "rdeep"}
end
local function args(ctx, f)
  if f == "act" then return ('"act", rnd(12)')
  elseif f == "raise" then return ""
  elseif f == "deep" then return tostring(R(DEEP and 170 or 40))
  elseif f == "rdeep" then return tostring(R(0, 60))
  elseif f == "lf1" then return iv(ctx) .. ", " .. pick{iv(ctx), "nil", '"3"', '"x"', "M"}
  elseif f == "lf5" then return pick{"{}", "{x = {y = 1}}", "nil"} end
  local a = vals(ctx)
  return iv(ctx) .. (a ~= "" and ", " .. a or "")
end
local function call(ctx)
  local f = callee(ctx)
  return f .. "(" .. args(ctx, f) .. ")"
end
local function wrapbody(ctx, head, tail, n, t)  -- a function expression
  w("%s", head); ind = ind + 1
  block(fsub(ctx, t), n)
  ind = ind - 1; w("%s", tail)
end

local S = {}     -- statement kinds: {weight, function (ctx, depth budget)}
local function stat(wt, f) S[#S + 1] = {wt, f} end

stat(NUMERIC and 30 or 8, function(ctx)
  for _ = 1, R(NUMERIC and 5 or 2) do
    local v, f = pick(ctx.vars), pick(ctx.fl)
    w("%s", pick{
      ("%s = %s + %s * %d"):format(v, v, iv(ctx), R(9)),
      ("%s = (%s ~ %s) & 0xffff"):format(v, v, iv(ctx)),
      ("%s = %s * 0.5 + %s"):format(f, f, iv(ctx)),
      ("%s = %s - %s * 0.25"):format(f, f, pick(ctx.fl)),
      ("A[%s %% 8 + 1] = %s & 1023"):format(iv(ctx), iv(ctx)),
      ("%s = %s + A[%s %% 8 + 1]"):format(v, v, iv(ctx)),
      ("if %s > %s then %s = %s - 1 end"):format(v, iv(ctx), v, v),
      ("%s = lf1(%s, 3) & 0xfffff"):format(v, iv(ctx)),
      ("%s = lf2(%s, %s)"):format(v, iv(ctx), iv(ctx)),
      ("%s = lf3(A, %s %% 8 + 1) & 0xffff"):format(v, iv(ctx)),
    })
  end
end)
stat(NUMERIC and 9 or 3, function(ctx)     -- integer <-> float (never a float with a fraction)
  local v = pick(ctx.vars)
  w("%s", pick{
    ("if %s then %s = %s + 0.0 end"):format(cond(), v, v),
    ("if %s then %s = math.tointeger(%s) or 1 end"):format(cond(3), v, v),
    ("if %s then A[%s %% 8 + 1] = %s end"):format(cond(12), iv(ctx), pick{"4.0", "nil", '"5"', "M", "2"}),
    ("%s = %s // 1 | 0"):format(v, v),
    ("if %s then %s = %s end"):format(cond(20), v, pick{'"9"', "nil", "M", "{}"}),
  })
end)
stat(NUMERIC and 10 or 4, function(ctx)    -- a small local function over the frame's variables
  local n, v, u = new("g"), pick(ctx.vars), pick(ctx.vars)
  if #ctx.lfn > 0 and R(3) > 1 then
    w("%s = %s(%s)", v, pick(ctx.lfn), iv(ctx)); return
  end
  w("local function %s(d) %s end", n, pick{
    ("%s = %s + d; return %s"):format(v, v, v), ("return %s * 2 + d"):format(v),
    ("%s = (%s + d) & 0xffff; %s = %s; return d"):format(v, u, u, v),
    ("if d %% 5 == 4 then %s = %s - 1; return %s end return d + %s"):format(v, v, v, u),
    ("local t = %s; %s = %s; return t + d"):format(v, v, u)})
  ctx.lfn[#ctx.lfn + 1] = n
  w("for j = 1, %d do %s = %s + %s(j) & 0xffffff end", R(3, 25), u, u, n)
end)
stat(8, function(ctx) local a = vals(ctx)
  w('ev("%s"%s)', new("p"), a ~= "" and ", " .. a or "") end)
stat(12, function(ctx) local n = new("c")
  if R(3) > 1 then w('local %s <close> = C("%s")', n, n)
  else     -- a handler that is a closure over the variables around it
    local v = pick(ctx.vars)
    w("local %s <close> = setmetatable({name = \"%s\"}, {__close = function(o, e)", n, n)
    ind = ind + 1
    w('%s = %s + 1; ev("clo", o, e, %s)', v, v, iv(ctx))
    block(fsub(ctx), R(2)); ind = ind - 1; w("end})")
  end
end)
stat(5, function(ctx) w("do"); ind = ind + 1; block(sub(ctx), R(3)); ind = ind - 1; w("end") end)
stat(7, function(ctx) w("if %s then", pick{cond(), "rnd(2) == 0", iv(ctx) .. " % 3 == 1"})
  ind = ind + 1; block(sub(ctx), R(2)); ind = ind - 1
  if R(3) == 1 then w("else"); ind = ind + 1; block(sub(ctx), R(2)); ind = ind - 1 end
  w("end") end)
local function loopbody(ctx, t)
  ind = ind + 1; w("if fuel <= 0 then break end")
  local lab = R(2) == 1 and new("cont")
  t = t or {}; t.loop = true; t.cont = lab or false
  block(sub(ctx, t), R(2, 5))
  if lab then w("::%s::", lab) end
  ind = ind - 1
end
stat(NUMERIC and 25 or 14, function(ctx)
  local v = new("i")
  local ro = table.move(ctx.ro, 1, #ctx.ro, 1, {}); ro[#ro + 1] = v
  w("for %s = %s do", v, pick{"1, " .. R(2, NUMERIC and 40 or 9), R(3, 9) .. ", 1, -1", "0, " .. R(6, 20) .. ", 3",
     "1, " .. iv(ctx) .. " % 7"})
  loopbody(ctx, {ro = ro}); w("end") end)
stat(4, function(ctx)
  local v = new("n"); w("local %s = 0", v)
  ctx.vars[#ctx.vars + 1] = v
  if R(2) == 1 then w("while %s < %d do", v, R(2, 9)); ind = ind + 1; w("%s = %s + 1", v, v); ind = ind - 1
    loopbody(ctx); w("end")
  else
    w("repeat"); ind = ind + 1; w("%s = %s + 1", v, v)
    if R(2) == 1 then w('local %s <close> = C("rc")', new("c")) end
    if R(2) == 1 then w('LF[#LF + 1] = function(d) %s = %s + d; return %s end', v, v, v) end
    ind = ind - 1
    local lab = ctx.cont; ctx.cont = false
    ind = ind + 1; block(sub(ctx, {loop = true, cont = false}), R(3)); ind = ind - 1
    ctx.cont = lab
    w("until fuel <= 0 or %s >= %d", v, R(2, 7))
  end end)
stat(10, function(ctx)
  local k, v = new("k"), new("v")
  local ro = table.move(ctx.ro, 1, #ctx.ro, 1, {}); ro[#ro + 1] = k
  w("for %s, %s in %s do", k, v, pick{"iter(" .. R(6) .. ")", "iter(" .. R(6) .. ")", "ipairs(A)",
     ("wrap(function(a) for i = 1, %d do a = yield(i, a) end end)"):format(R(4)),
     ("function(s, c) if c < %d then return c + 1, s end end, 5, 0, C(\"gc\")"):format(R(5))})
  loopbody(ctx, {ro = ro}); w("end") end)
stat(8, function(ctx)    -- closures that share variables with the frame
  local v = R(2) == 1 and pick(ctx.vars) or new("u")
  if v:sub(1, 1) == "u" and not table.concat(ctx.vars, " "):find(v .. "%f[%D]") then
    w("local %s = %s", v, iv(ctx)); ctx.vars[#ctx.vars + 1] = v
  end
  for _ = 1, R(2) do
    w("LF[#LF + 1] = %s", pick{
      ("function(d) %s = %s + d; return %s end"):format(v, v, v),
      ("function(d) local o = %s; %s = d; return o end"):format(v, v),
      ("lf4(%s)"):format(v),
      ("function(d) local o = %s; o = Y(o, d); %s = math.tointeger(o) or 1; return %s end"):format(v, v, v)})
  end end)
stat(7, function(ctx) w('if #LF > 0 then ev("lf", %s(LF[rnd(#LF) + 1], rnd(5))) end',
  pick{"pcall", "pcall", "(function(f, a) return f(a) end)"}) end)
-- (not with the generational collector: an old closure joined to the variable
-- of a young coroutine breaks stock's 'remarkupvals', lgc.c)
if not GC then stat(2, function(ctx) w("if #LF > 1 then debug.upvaluejoin(LF[rnd(#LF) + 1], 1, LF[rnd(#LF) + 1], 1) end") end) end
stat(8, function(ctx)     -- leave: break, goto, return
  local k = R(5)
  if ctx.loop and k <= 2 then w("if %s then break end", cond())
  elseif ctx.cont and k <= 4 then w("if %s then goto %s end", cond(), ctx.cont)
  else w("if %s then return %s end", cond(), pick{vals(ctx), vals(ctx), call(ctx), "Y(" .. iv(ctx) .. ")", "yield()"}) end end)
stat(9, function(ctx) w("if %s then %s end", cond(R(5, 14)), pick{"raise()", "raise()",
    'error("m" .. ' .. iv(ctx) .. ")", ("local z = %s + nil"):format(iv(ctx)),
    ("local z = {} < %s"):format(iv(ctx)), "local z; z()", ("local z = %s .. {}"):format(iv(ctx)),
    "local z = #5", ("for z = 1, 10, 0 do end"), "for z = 1, {} do end", "for z in 5 do end",
    "local z = 1 // 0", "local z = 1.5 | 1", "local z = -{}", 'string.rep()', "lf5(5)", "lf1({}, 2)",
    "assert(false)", 'assert(nil, M)', "setmetatable(1, 2)", "local z <close> = 42"}) end)
stat(12, function(ctx)
  local v = pick(ctx.vars)
  w("%s", pick{
    ("yield(%s)"):format(iv(ctx)),
    ("ev('y', Y(%s))"):format(vals(ctx)),
    ("ev('y', yield(%s))"):format(iv(ctx)),
    ("if isyieldable() then %s = %s + (math.tointeger(yield(%s)) or 0) end"):format(v, v, iv(ctx)),
    ("if %s then yield(%s) end"):format(cond(), iv(ctx)),
    ("local a, b = Y(%s, 2); ev('ab', a, b)"):format(iv(ctx)),
    ("%s = yield(%s) or %s"):format(v, v, iv(ctx)),
    ("if %s then for a in yield, %s do ev('ty', a) if %s then break end end end"):format(cond(), iv(ctx), "rnd(2) == 0"),
  }:gsub("local a, b = (.*)", "do local a, b = %1 end")) end)
stat(6, function(ctx)    -- metamethods
  local v = pick(ctx.vars); local i = iv(ctx)
  w("%s", pick{("%s = %s + (%s + M)"):format(v, v, i), ("ev('mm', M - %s)"):format(i), ("%s = M[%s]"):format(v, i),
     ("M[%s] = %s"):format(i, v), ("M.x = M.y"), ("if M < %s then ev('lt') end"):format(i),
     ("if M == M2 then %s = %s + 1 end"):format(v, v), ("ev('cc', %s .. M .. 'z')"):format(i),
     ("%s = #M"):format(v), ("%s = -M"):format(v), ("ev('call', M(%s))"):format(i),
     ("while M >= %s do ev('le') break end"):format(i)}) end)
stat(7, function(ctx) w("%s", pick{"ev('r', " .. call(ctx) .. ")", call(ctx),
     "local _ = " .. call(ctx)}) end)
stat(13, function(ctx)
  local x = R(3) == 1
  local h = "H[" .. R(7) .. "]"
  if R(4) == 1 then
    local f = callee(ctx)
    if x then w("ev('xp', xpcall(%s, %s, %s))", f, h, args(ctx, f) ~= "" and args(ctx, f) or "nil")
    else w("ev('pc', pcall(%s, %s))", f, args(ctx, f) ~= "" and args(ctx, f) or "nil") end
    return
  end
  local a = new("a")
  local ro = table.move(ctx.ro, 1, #ctx.ro, 1, {}); ro[#ro + 1] = a
  local va = R(3) == 1
  wrapbody(ctx, ("ev('%s', %s(function(%s%s)"):format(x and "xp" or "pc", x and "xpcall" or "pcall", a, va and ", ..." or ""),
    ("end%s, %s))"):format(x and ", " .. h or "", iv(ctx)), R(4), {ro = ro, va = va}) end)
stat(12, function(ctx)
  local a, co = new("a"), new("co")
  local ro = table.move(ctx.ro, 1, #ctx.ro, 1, {}); ro[#ro + 1] = a
  local va = R(3) == 1
  local wr = R(4) == 1
  w("do"); ind = ind + 1
  wrapbody(ctx, ("local %s = %s(function(%s%s)"):format(co, wr and "wrap" or "create", a, va and ", ..." or ""), "end)", R(2, 5), {ro = ro, va = va})
  if wr then
    if R(3) == 1 then w("ev('w', %s(%s))", co, iv(ctx)) end
    w("for q = 1, %d do local ok, x = pcall(%s, q); ev('w', ok, x); if not ok then break end end", R(4), co)
  else
    if R(3) == 1 then w("CO[#CO + 1] = %s", co) end
    w("drive(%s, %s, %s)", co, pick{"rnd(7)", "50", "1", "2"}, iv(ctx))
    if R(3) == 1 then w("ev('tb', traceback(%s))", co) end
    if R(3) > 1 then w("ev('cl', status(%s), close(%s)); ev('st', status(%s), resume(%s))", co, co, co, co) end
  end
  ind = ind - 1; w("end") end)
stat(5, function(ctx) w("%s", pick{
  "if #CO > 0 then local c = CO[rnd(#CO) + 1]; ev('co', status(c), resume(c, 1)) end",
  "if #CO > 0 then local c = CO[rnd(#CO) + 1]; ev('coc', status(c), pcall(close, c)) end",
  "if #CO > 0 then ev('cot', traceback(CO[rnd(#CO) + 1])) end",
  "CO[#CO + 1] = running()",
  "if " .. cond(8) .. " then ev('self', pcall(close, running())) end",
  "if " .. cond(12) .. " then close() end",
  "ev('run', select(2, running()), status(running()), isyieldable())",
  "ev('tb', traceback('t'))",
  "ev('sort', pcall(table.sort, {3, 1, 2}, function(a, b) " .. pick{"yield(a)", "Y(b)", "if rnd(4) == 0 then raise() end"} .. " return a < b end))",
  "ev('gs', pcall(string.gsub, 'abc', '.', function(c) " .. pick{"Y(c)", "local x <close> = C('g')"} .. " return c .. c end))",
  "ev('ld', pcall(load, function() " .. pick{"Y(1)", "raise()"} .. " end))",
}) end)
stat(8, function(ctx)     -- through the C API
  local f = callee(ctx); local a = args(ctx, f); if a == "" then a = "nil" end
  w("%s", pick{
    ("ev('ck', K.callk(%s, %s))"):format(f, a), ("ev('pck', K.pcallk(%s, %s))"):format(f, a),
    ("ev('yk', K.yieldk(%d, %s))"):format(R(0, 3), iv(ctx)),
    ("if isyieldable() then ev('yk', K.yieldk(%d, %s)) end"):format(R(0, 3), iv(ctx)),
    ("ev('ktbc', K.tbc(C('k'), %s, %s))"):format(f, a), ("ev('kcs', pcall(K.closeslot, C('ks'), %s, %s))"):format(f, a),
    ("if #CO > 0 then ev('kr', pcall(K.resume, CO[rnd(#CO) + 1], %s)) end"):format(iv(ctx)),
    "if #CO > 0 then ev('kcl', pcall(K.close, CO[rnd(#CO) + 1])) end",
    ("if #CO > 0 then ev('kre', pcall(K.reuse, CO[rnd(#CO) + 1], %s, %s)) end"):format(f, a),
    ("K.hook(running(), rnd(60) + 1, %s)"):format(pick{"true", "false"}),
    ("if #CO > 0 then K.hook(CO[rnd(#CO) + 1], rnd(60) + 1, %s) end"):format(pick{"true", "false"}),
  })
end)
stat(8, function(ctx)
  local a = new("a"); local ro = table.move(ctx.ro, 1, #ctx.ro, 1, {}); ro[#ro + 1] = a
  wrapbody(ctx, ("ev('k', K.%s(function(%s)"):format(pick{"callk", "pcallk", "tbc(C('kt'), "} , a):gsub(", %(function", ", function"),
    "end, " .. iv(ctx) .. "))", R(4), {ro = ro}) end)
stat(DEEP and 5 or 1, function(ctx) w("%s", pick{
  ("ev('dp', pcall(deep, %d, 1))"):format(R(DEEP and 400 or 90)),
  ("ev('sel', select('#', unpack(A, 1, %d)))"):format(R(300)),
  ("ev('va', pcall(function(...) local c <close> = C('v'); return Y(select('#', ...)) end, unpack(A, 1, %d)))"):format(R(200)),
}) end)
if GC then stat(3, function(ctx) w("if %s then collectgarbage(%s) end", cond(6), pick{"", "'step'", "'generational'", "'incremental'"}) end) end

local function locals(n)
  local t = {}
  for i = 1, n do t[i] = "v" .. i end
  return table.concat(t, ", ")
end

local total = 0
for _, s in ipairs(S) do total = total + s[1] end
local budget, nest = 0, 0
function block(ctx, n)
  nest = nest + 1
  for _ = 1, n do
    budget = budget - 1
    if budget <= 0 or nest > 9 then
      if R(2) == 1 then w('ev("z", %s)', iv(ctx)) end
      break
    end
    local r, i = R(total), 1
    while r > S[i][1] do r = r - S[i][1]; i = i + 1 end
    S[i][2](ctx)
  end
  nest = nest - 1
end

local nf = R(3, 5)
for f = 1, nf do
  budget = nst // nf + 4
  local va = R(3) == 1
  w("F[%d] = function(a%s)", f, va and ", ..." or "")
  ind = 1
  w("if fuel <= 0 then return end")
  w("local x, y, f, g = 1, %d, 0.5, 2.0", R(9))
  w("if math.type(a) ~= 'integer' then a = 2 end")
  local ctx = {vars = {"x", "y"}, fl = {"f", "g"}, ro = {"a"}, lfn = {}, loop = false, cont = false, fn = f, va = va}
  block(ctx, 99)
  w("ev('end%d', x, y, f, g, a)", f)
  if R(2) == 1 then w("return %s", R(2) == 1 and "x, y" or call(ctx)) end
  ind = 0
  w("end")
end
w([[
SETL = %s
local ITERS, FAIL = tonumber(os.getenv("CORO_ITERS")) or 200, capi and os.getenv("CORO_FAIL")
local function main(i)
  local f = F[%d - i %% 3 %% %d]
  if i %% 3 == 0 then ev("main", pcall(f, i))
  else
    local co = create(f)
    drive(co, i %% 5 == 0 and 3 or 60, i)
    if i %% 7 == 0 then ev("tb", traceback(co)) end
    ev("fin", status(co), close(co))
  end
  for j = 1, #CO do ev("left", status(CO[j]), pcall(close, CO[j])) end
  for j = 1, #LF do ev("lfe", pcall(LF[j], j)) end
end
for i = 1, ITERS do
  it, seq, rs, fuel, LF, CO, depth = i, 0, i * 7919 + %d, 90, {}, {}, 0
  for j = 1, 8 do A[j] = j end
  if FAIL then     -- a request for memory fails somewhere in the iteration
    collectgarbage(); collectgarbage("stop")
    K.failat(rnd(i %% 2 == 0 and 1000 or 200) + 1)
    local ok, e = pcall(main, i)
    local k = K.failat(0); ev("fail", k < 0 and k or "?", ok, e)
  else main(i) end
end]], tostring(seed % 4 == 1), nf, nf, seed)
if DEEP then w([[
-- stack overflow and C stack overflow, with variables to close, and again
-- right after recovering from one.  (A collection inside a handler shrinks
-- the stack and so ends its "error in error handling" state: no collector.)
collectgarbage(); collectgarbage("stop")
do
  local n
  -- (large frames: fewer levels up to the limit of a million slots)
  local function so(k) n = k; local %s; local t = so(k + 1); return t end
  local function sc(k) n = k; local %s; if k %% 100 == 0 then local c <close> = setmetatable({name = k}, {__close = function(o, e)
      if k %% 2000 == 0 then ev("soc", o, #tostring(e) > 0, pcall(so, 1)) end end}); return (sc(k + 1)) end
    return (sc(k + 1)) end
  local function cs(k) n = k; return (select(2, pcall(cs, k + 1))) end
  local function cw(k) n = k; return wrap(cw)(k + 1) end
  local mt = {}; mt.__index = function(t, k) n = k; return t[k + 1] end
  local ix = setmetatable({}, mt)
  local function cl(k) n = k; local c <close> = setmetatable({}, {__close = function() cl(k + 1) end}) end
  fuel, it, seq = 1e9, 0, 0
  for r = 1, 2 do
    n = 0; ev("so", pcall(so, 1)); ev("n", n)
    n = 0; ev("sc", pcall(sc, 1)); ev("n", n)
    n = 0; ev("xso", xpcall(so, function(e) ev("h", e, n); return e end, 1)); ev("n", n)
    n = 0; ev("xsh", xpcall(so, function(e) return so(1) end, 1)); ev("n", n)
    n = 0; ev("cs", pcall(cs, 1)); ev("n", n)
    n = 0; ev("cw", pcall(cw, 1)); ev("n", n)
    n = 0; ev("ix", pcall(function() return ix[1] end)); ev("n", n)
    n = 0; ev("cl", pcall(cl, 1)); ev("n", n)
    n = 0; ev("co", resume(create(so), 1)); ev("n", n)
    n = 0; ev("cco", resume(create(cs), 1)); ev("n", n)
    n = 0; ev("cocl", resume(create(cl), 1)); ev("n", n)
  end
end]], locals(R(60, 180)), locals(R(60, 180))) end
io.write(table.concat(out, "\n"), "\n")
