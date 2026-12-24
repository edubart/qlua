-- Tracebacks and debug.getinfo of frames of every kind.
local L = dofile "../_lib.lua"
local strip = L.strip
local tb = debug.traceback
local function show(name, s) print("== " .. name); print((strip(s):gsub("\n[^\n]*_lib.lua[^\n]*", ""))) end
local obj = {}
function obj.field() return tb "in field" end
function obj:method(n) if n == 0 then return (tb("in method")) end local r = self:method(n - 1); return r end
function globalfn(n) local r = obj.field(); return r end
local function lcl() local s = globalfn(1) return s end
for i = 1, 5 do local s = lcl(); if i == 1 or i == 5 then show("fields " .. i, s) end end
show("method", obj:method(2)); show("long", obj:method(40))
local function tail(n) if n == 0 then return tb "tail" end return tail(n - 1) end
show("tail", tail(5)); show("pcall", select(2, pcall(lcl))); show("handler", select(2, xpcall(function() local x = nil; x() end, tb)))
show("sort", (function() local s; table.sort({2, 1}, function(a, b) s = tb("cmp"); return a < b end) return s end)())
show("gsub", (function() local s; ("x"):gsub("x", function() s = tb("cb") end) return s end)())
local mt = {}; for _, e in ipairs{"add", "index", "newindex", "concat", "eq", "lt", "len", "unm", "call", "close", "tostring"} do mt["__" .. e] = function() mt.s = tb(e); return "r" end end
local o = setmetatable({}, mt)
for _, f in ipairs{function() local r = o + 1 end, function() local r = o.x end, function() o.x = 1 end, function() local r = o .. "s" end, function() local r = o == setmetatable({}, mt) end, function() local r = o < o end, function() local r = #o end, function() local r = -o end, function() o(1) end, function() local c <close> = o end, function() tostring(o) end} do f(); f(); show("mm", mt.s) end
for x in function(s, k) if not k then mt.s = tb "iter"; return 1 end end do end; show("iter", mt.s)
show("load", load("local s = ... return (s 'loaded')", "=chunk")(tb)); show("levels", tb("lev", 1)); show("levels", tb("lev", 2)); print(tb("x", 50), tb({}) ~= nil, tb(nil) ~= nil, tb(5))
local co = coroutine.create(function(a) local function inner() coroutine.yield(1) error "oops" end inner() end); show("co0", tb(co)); coroutine.resume(co); show("co", tb(co)); show("co", tb(co, "msg")); show("co", tb(co, nil, 1)); coroutine.resume(co); show("dead", tb(co)); show("wrap", select(2, pcall(coroutine.wrap(function() local x = nil; x.y = 1 end))))
-- getinfo: every field, of frames and of functions
local function info(f, what)
  local i = debug.getinfo(f, what); if not i then return "nil" end
  local ks = {} for k in pairs(i) do ks[#ks + 1] = k end table.sort(ks)
  for n, k in ipairs(ks) do local v = i[k]; if k == "activelines" then local l = {} for q in pairs(v) do l[#l + 1] = q end table.sort(l); v = "{" .. table.concat(l, ",") .. "}" elseif type(v) == "function" then v = "f" end ks[n] = k .. "=" .. tostring(v):gsub("\n.*", "...") end
  return table.concat(ks, " ")
end
local function sample(a, b, ...)
  local x = 1

  return x end
for _, f in ipairs{sample, print, load("return 1", "=(x)"), load("\n\nreturn 1", "@f.lua"), load("x = 1\ny = 2"), load(string.dump(sample, true))} do print(info(f)); print(info(f, ">" and "SL")) end
local function frame(...) local r = {}; for lv = 0, 5 do r[#r + 1] = lv .. " " .. info(lv + 1, "nSlutr") end return table.concat(r, "\n") end
local function viatail(...) return frame(...) end
local r = frame(1, 2, 3); print(r); r = viatail(1); print(r); r = obj.x or frame(); print(r); local _, r = pcall(frame, 1, 2); print(r); print(debug.getinfo(100), pcall(debug.getinfo, 1, "X"), pcall(debug.getinfo, 1, ">f"), pcall(debug.getinfo, "x"))
for i = 1, 40 do local a = debug.getinfo(1, "l").currentline
  local b = debug.getinfo(1, "l").currentline; if i % 39 == 1 then print(i, b - a) end end
-- an error that nobody catches: the interpreter prints the traceback
local function last(n) if n == 0 then local t = setmetatable({}, {__index = function(t, k) error("no field " .. k, 2) end}); return t.missing .. "" end last(n - 1); return 1 end
last(3)
