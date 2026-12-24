-- pcall of Lua functions inlined in regions: errors, exits, yields, to-be-closed
-- variables, hooks and tracebacks in the middle of the function called
-- mutate: t2.pcall.tail t2.pcall.top t2.pcall.count t2.pcall.mm t2.pcall.poll
local function run (name, f, ...) print(name, pcall(f, ...)) end
local function many (...) return ... end
local function warm () many(many(many(1))) end  -- (CallInfos, after an error)

-- numbers of arguments and results; errors at some turns; types that change
local function g (a, b, c) return a, b, c end
local function h (x) return x + 1 end
local function z () end
local T = setmetatable({}, {__add = function (a, b) return b * 2 end, __index = function (t, k) return k .. "!" end})
local function counts (n, x)
  local s, r = 0, nil
  for i = 1, n do
    local a, b, c, d, e = pcall(g, i, 2)
    local f = pcall(g, i, 2, 3, 4)
    pcall(z)
    local p, q = pcall(z)
    if pcall(h, i) then s = s + 1 else s = s - 1000 end
    if not pcall(h, i) then s = s - 1000 end
    local ok, v = pcall(h, i == x and T or i == x + 1 and {} or i == x + 2 and "7" or i)
    if not ok then r = v; v = 0.5 end
    s = s + v + b + c + (d and 100 or 1) + (e and 100 or 1) + (f == true and 1 or 0) + (p and q == nil and 1 or 0)
    a = ok == a
    if a then s = s + 1 end
  end
  return s, r
end
for r = 1, 4 do run("counts", counts, 300, 150 * (r - 1)) warm() end

-- an error from a depth of inlined functions, in a loop inside, with an operator
local C = setmetatable({}, {__index = function (t, k) return function (x) return x.v[k] end end})
local Obj = {}; Obj.__index = Obj
Obj.__add = function (a, b) return a.v + b end
Obj.__lt = function (a, b) return a.v < b.v end
function Obj.get (o, i) local s = 0 for k = 1, 3 do s = s + o.t[k] end return s + i end
local function inner (o, i) local x = o:get(i) return x * 2, o + i end
local function outer (o, i, j) local a, b = inner(o, i); if i == j then b = b .. nil end return a + b end
local function deep (n, j, break_)
  local o = setmetatable({v = 3, t = {1, 2, 3}}, Obj)
  local s, msg = 0, nil
  for i = 1, n do
    if i == break_ then o.t[2] = "x" elseif i == break_ + 1 then o.t[2] = 2; o.v = {} elseif i == break_ + 2 then o.v = 3 end
    local ok, v = pcall(outer, o, i, j)
    if ok then s = s + v else msg = v; s = s + 1 end
  end
  return s, msg
end
for r = 0, 3 do run("deep", deep, 400, 100 * r, 77 * r + 1) warm() end

-- the function changes, pcall changes
local function id (x) return x end
local function neg (x) return -x end
local function change (n, fs, k)
  local s, pcall = 0, k == 0 and function (f, x) return f(x), 5 end or pcall
  for i = 1, n do
    local ok, v = pcall(fs[i % #fs + 1], i)
    s = s + (v or 0) + (ok and 1 or 0)
  end
  return s
end
for _, fs in ipairs {{id}, {id}, {neg}, {id, neg}, {id, math.abs}, {id, 7}, {id, error}, {id, setmetatable({}, {__call = function (_, x) return x * 3 end})}} do
  run("change", change, 500, fs, 1) warm()
end
run("change", change, 500, {id}, 0)

-- closures made in the loop, upvalues of the running function
local function clos (n, m)
  local s, t = 0, {}
  for i = 1, n do
    local ok, e = pcall(function (k) s = s + k; if i > m then error({i}) end return s end, i)
    if not ok then t[#t + 1] = e[1] end
  end
  return s, #t, t[1]
end
run("clos", clos, 300, 1e9) run("clos", clos, 300, 280) warm() run("clos", clos, 300, 1e9)

-- where the error is seen: levels, traceback, names
local lines = {}
local function where (i, j)
  local x = i * 2
  if i == j then lines[#lines + 1] = debug.traceback("tb", 1); error("here " .. x) end
  if i == j + 1 then local info = debug.getinfo(2, "S"); lines[#lines + 1] = info.what .. tostring(select(2, debug.getlocal(1, 3))) error("two", 2) end
  if i == j + 2 then lines[#lines + 1] = tostring(select(2, debug.getlocal(3, 1))); return pcall(error) end
  return x, i
end
local function levels (n, j)
  local r = {}
  for i = 1, n do
    local ok, v, w = pcall(where, i, j)
    if not ok or v ~= 2 * i then r[#r + 1] = tostring(ok) .. tostring(v) .. tostring(w) end
  end
  return table.concat(r, ";")
end
for r = 1, 3 do run("levels", levels, 300, 140) warm() end
print((table.concat(lines, "\n"):gsub("0x%x+", "PTR")))

-- yields in the function called, errors after them, in a coroutine and nested
local yield = coroutine.yield
local function yi (i, m)
  local c <close> = i % m == 0 and setmetatable({}, {__close = function (_, e) yield("close" .. tostring(e and 1)) end}) or nil
  if i % m == 0 then local v = yield(i); if v == "err" then error("after yield " .. i, 0) end return v end
  return i
end
local function yq (i, m) if i % m == 0 then local v = yield(i); if v == "err" then error("yq " .. i, 0) end return v end return i end
local function co (n, m, f)
  local s = 0
  for i = 1, n do
    local ok, v = pcall(f, i, m)
    s = s + (ok and v or 1000)
    if not ok and i > n - m then s = s .. v; break end
  end
  return s
end
for _, f in ipairs {yi, yq} do for r = 1, 3 do
  local c, k = coroutine.wrap(co), 0
  local v = c(400, 90 + r, f)
  local out = {}
  while type(v) == "number" and v % (90 + r) == 0 and v <= 400 or type(v) == "string" and v:find("^close") do
    k = k + 1; out[#out + 1] = tostring(v)
    v = c(k % 2 == 0 and "err" or 5)
  end
  print("co", v, table.concat(out, " "))
end end
print(pcall(co, 300, 200, yq))  -- outside of a coroutine

-- a hook set in the function called (it leaves the region)
local seen = {}
local function hk (i, j)
  if i == j then debug.sethook(function (e, l) seen[#seen + 1] = e .. tostring(l) end, "crl") end
  local y = i + 1
  if i == j + 1 then debug.sethook() end
  return y
end
local function hooks (n, j) local s = 0 for i = 1, n do local ok, v = pcall(hk, i, j) s = s + v end return s end
run("hooks", hooks, 300, 1000) run("hooks", hooks, 300, 200)
print(#seen, table.concat(seen, " "))

-- pcall in a function called by pcall; metamethods between
local M = setmetatable({}, {__index = function (t, k) local ok, v = pcall(h, k) return ok and v or "bad" end})
local function nest (i, j) local ok, v = pcall(h, i == j and M or i) return ok, v, M[i == j and j or i] end
local function nested (n, j)
  local s, r = 0, ""
  for i = 1, n do
    local a, b, c, d = pcall(nest, i, j)
    if b then s = s + c + d else r = r .. c .. tostring(d) end
  end
  return s, r
end
run("nested", nested, 300, 1000) run("nested", nested, 300, 250) warm()

-- deep recursion of C calls: the limit is met at the same place
local function rec (n) local s = 0 for i = 1, 20 do local ok, v = pcall(h, i) if ok then s = s + v end end
  if n == 0 then return s end
  local ok, v = pcall(rec, n - 1) if ok and type(v) == "number" then return v + s else return v end end
print(rec(50), rec(250), rec(180), rec(192))

-- a tail call in the function called; values left open when it is left; an error under a metamethod
local function last (i, j) if i == j then return (debug.traceback("tail"):gsub("0x%x+", "PTR")) end return i, 2 end
local function tail (i, j) return last(i + 1, j) end
local function pack2 (...) return select("#", ...), (select(-1, ...)) end
local function open (i, j) return pack2(i, h(i == j and M or i)) end
local E = setmetatable({}, {__index = function (t, k) return k + (k == 200 and M or 1) end})
local function meta (i) return E[i] end
local function rest (n, j)
  local s, r = 0, {}
  for i = 1, n do
    local ok, v, w = pcall(tail, i, j)
    if type(v) == "string" then r[#r + 1] = v else s = s + v + w end
    ok, v, w = pcall(open, i, j)
    if ok then s = s + v + w else r[#r + 1] = v end
    ok, v = pcall(meta, i)
    if ok then s = s + v else r[#r + 1] = v end
  end
  return s, table.concat(r, "\n")
end
run("rest", rest, 300, 1000) warm() run("rest", rest, 300, 250) warm()
local c = coroutine.wrap(rest) print(c(300, 240)) print(rec(50), rec(250), rec(180), rec(192))

-- exits inside: an operand of another type, whose metamethod looks around
local depth
function depth (n) local ok, v = pcall(depth, n + 1) return ok and v or n end
local acts, note = {}, nil
local X = setmetatable({}, {__add = function (_, b) note = acts.now() return b end})
local function add (x) return x + 1 end
local function viatail (x) return add(x) end
local IX = setmetatable({}, {__sub = function (_, k) return k + 1 end})
local function viamm (x) return IX - x end
local second = function (a, b) return a + b end
local function viaopen (x) return second(x, add(x)) end
local function trace () return (debug.traceback("tb", 1):gsub("0x%x+", "PTR")) end
local function fail () error("fail " .. depth(0)) end
local function hook ()
  local t = {}
  debug.sethook(function (e, l) t[#t + 1] = l end, "l")
  return t
end
for _, name in ipairs {"depth", "trace", "fail", "hook"} do
  acts.now = ({depth = function () return depth(0) end, trace = trace, fail = fail, hook = hook})[name]
  for k, f in ipairs {add, viatail, viamm, viaopen} do
    local mk = load("local X, pcall = ... return function (f, n, j) local s = 0 for i = 1, n do local ok, v = pcall(f, i == j and X or i)\nif ok then s = s + v * 2 + i else s = s - 1 end\nend return s end")
    local loop = mk(X, pcall)
    loop(f, 300, 0) warm()
    note = nil
    local s = loop(f, 300, 250)
    debug.sethook()
    if type(note) == "table" then note = #note .. " " .. table.concat(note, " ", 1, 20) end
    print(name, k, s, note, depth(0))
    print(select(2, coroutine.wrap(function () local s = loop(f, 300, 200) debug.sethook() return s, depth(0) end)()))
  end
end

-- left at a call that takes all results of another
local F = {}
local function viafield (x) return F.f(x, add(x)) end
local function opens (n, j)
  local s = 0
  F.f = function (a, b, c) return a + b end
  for i = 1, n do
    if i == j then F.f = function (...) return select("#", ...) + select(-1, ...) end end
    local ok, v = pcall(viafield, i)
    if ok then s = s + v * 2 + i else s = s - 1 end
  end
  return s
end
warm() print(opens(300, 0)) warm() print(opens(300, 250), opens(300, 299), opens(300, 280))
