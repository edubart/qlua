-- testes-jit/fuzzgen_all.lua SEED: what regions do about tables looked up in
-- every turn, values that nobody reads, functions with '...', iterators in Lua,
-- tables that are not created and operators, all in the same loops; with hooks,
-- coroutines, errors, changed metatables and collections in rare turns.
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out, ind = {}, ""
local function w (...) out[#out + 1] = ind .. table.concat({...}) .. "\n" end
w [[
local select, type = select, type
local insert, remove = table.insert, table.remove
local yield, floor, min, max = coroutine.yield, math.floor, math.min, math.max
local co, up, sub = false, 1, 2.5
local function cut (x)
  if type(x) ~= "number" then return 3 end
  if x ~= x or x > 1e6 or x < -1e6 then return 1 end
  return x
end
local function show (x)
  if type(x) == "table" then local v = rawget(x, "x"); return "T" .. (type(v) == "table" and "T" or tostring(v)) end
  if type(x) == "function" then return "F" end
  return tostring(x)
end
local V = {}; V.__index = V
local function vec (x, y) return setmetatable({x = x, y = y}, V) end
function V.__add (a, b) return vec(a.x + b.x, a.y + b.y) end
function V.__sub (a, b) return setmetatable({x = a.x - b.x, y = a.y - b.y}, V) end
function V.__mul (a, k) return vec(a.x * k, a.y * k) end
function V.__unm (a) return vec(-a.x, a.y) end
function V.__eq (a, b) return a.x == b.x end
function V.__lt (a, b) return a.x < b.x end
function V.__le (a, b) return a.x <= b.x end
function V:len () return self.x * self.x + self.y end
function V:step (d, ...) self.x = cut(self.x + d); return self, ... end
local P = setmetatable({}, {__index = function (t, k) up = cut(up + 1); return k == "x" and up or nil end,
  __newindex = function (t, k, v) sub = cut(v) end,
  __add = function (a, b) return cut(type(a) == "table" and b or a) + 1 end})
local function fresh ()
  local g, os = {}, {}
  for i = 1, 6 do g[i] = {}; for j = 1, 6 do g[i][j] = (i * j) % 5 + (i == 3 and 0.5 or 0) end end
  for i = 1, 6 do os[i] = vec(i, i / 2); os[i].w = g[i % 6 + 1]; os[i].n = 0 end
  for i = 1, 6 do os[i].next = os[i % 6 + 1] end
  return g, os, {g = g, os = os, k = 1, v = vec(1, 2), l = {1, 2.5}}
end
local G, OS, W = fresh()
local fs, nop = {}, function () end
local log
local function look (lv)
  local r = {}
  for i = 1, 40 do
    local n, v = debug.getlocal(lv + 1, i)
    if not n then break end
    if n:sub(1, 1) ~= "(" then r[#r + 1] = n .. "=" .. show(v) end
  end
  for i = -1, -4, -1 do
    local n, v = debug.getlocal(lv + 1, i)
    if not n then break end
    r[#r + 1] = i .. "=" .. show(v)
  end
  return table.concat(r, " ")
end]]
-- helper functions, some with '...'
local NF = R(3, 6)
local arity = {}
local function helperbody (k, va)
  local r = R(9)
  if r == 1 then return "local q = a + (b or 1); return q, a" end
  if r == 2 and va then return "local p, q = ...; return cut(p) + a, select('#', ...)" end
  if r == 3 and va then return "local t = {...}; return cut(t[1]) + #t, t[2]" end
  if r == 4 and va then return "if a > 40 then return ... end return a + 1, ..." end
  if r == 5 then return "local t = {x = a, y = b}; if a % 7 == 3 then up = t.y end return t.x" end
  if r == 6 then return "up = cut(up + a); return up, sub" end
  if r == 7 then return "local v = vec(a, 1) + vec(1, a); return v.x, v.y" end
  if r == 8 and k > 1 then return "return h" .. R(k - 1) .. "(a + 1, b" .. (va and ", ..." or ", a") .. ")" end
  return "local c = a * 2; a = c - 1; if b then return a end return c"
end
for k = 1, NF do
  local va = R(2) == 1
  w("local function h", k, va and " (a, b, ...)" or " (a, b)", " a = cut(a) + 0; b = b and cut(b); ", helperbody(k, va), " end")
end
-- iterators
local NI = R(2, 4)
for k = 1, NI do
  local r = R(6)
  local extra = pick {"", "", "up = cut(up + c); ", "if co and c % 4 == 1 then yield(c) end; ", "local q = {x = c}; up = q.x; "}
  w("local function it", k, " (t, n)")
  if r == 1 then w("  local c = 0; return function () c = c + 1; ", extra, "local v = t[c]; if v ~= nil then return c, v end end")
  elseif r == 2 then w("  return function (s, c) c = c + 1; ", extra, "if c <= s then return c, c * 0.5, up end end, n, 0")
  elseif r == 3 then w("  return function (s, c) c = c + 1; ", extra, "local v = s[c]; if v ~= nil then return c, v, c + 1 end end, t, 0")
  elseif r == 4 then w("  local x, y = 0, 1; return function () local c = x; x = x + 1; if x > 3 then x = 1; y = y + 1 end; ", extra, "if y <= 2 then return x, y end end")
  elseif r == 5 then w("  return function (s, c) ", extra, "if c > 0 then return c - 1, s[c] end end, t, n")
  else w("  return function (o, c) c = c + 1; ", extra, "if c < 5 then o = OS[c]; return c, o.x, o.y end end, OS[1], 0") end
  w("end")
end
-- expressions
local nv
local function int (vars) return pick {"i % 6 + 1", "j % 6 + 1", "k % 6 + 1", tostring(R(6)), "floor(cut(a)) % 6 + 1", "i * 3 % 6 + 1", "1"} end
local function vname () return pick {"p", "q"} end
local function num (d)
  local r = R(28)
  if d > 2 or r <= 5 then return pick {"a", "b", "c", "i", "j", "k", "a", "b"} end
  if r == 6 then return pick {"1", "2", "0.5", "3", "0", "-1", "1.5"} end
  if r <= 10 then return "(" .. num(d + 1) .. pick {" + ", " - ", " * ", " + "} .. num(d + 1) .. ")" end
  if r == 11 then return "G[" .. int() .. "][" .. int() .. "]" end
  if r == 12 then return "row[" .. int() .. "]" end
  if r == 13 then return "W.g[" .. int() .. "][" .. int() .. "]" end
  if r == 14 then return "W.os[" .. int() .. "].x" end
  if r == 15 then return "o.w[" .. int() .. "]" end
  if r == 16 then return "o.next." .. pick {"x", "y", "n"} end
  if r == 17 then return "(" .. vname() .. " + " .. vname() .. ")." .. pick {"x", "y"} end
  if r == 18 then return "(" .. vname() .. " * " .. num(d + 1) .. " - " .. vname() .. "):len()" end
  if r == 19 then return "cut(h" .. R(NF) .. "(" .. num(d + 1) .. ", " .. num(d + 1) .. (R(2) == 1 and ", " .. num(d + 1) .. ", b" or "") .. "))" end
  if r == 20 then return "select('#', h" .. R(NF) .. "(" .. num(d + 1) .. "))" end
  if r == 21 then return "vec(" .. num(d + 1) .. ", " .. num(d + 1) .. ")." .. pick {"x", "y"} end
  if r == 22 then return pick {"min", "max"} .. "(" .. num(d + 1) .. ", " .. num(d + 1) .. ", 3)" end
  if r == 23 then return "cut(P.x)" end
  if r == 24 then return "cut(P + " .. num(d + 1) .. ")" end
  if r == 25 then return pick {"up", "sub"} end
  if r == 26 then return "#" .. pick {"row", "G", "{a, b, c}"} end
  if r == 27 then return "({x = " .. num(d + 1) .. ", y = 1}).x" end
  return vname() .. "." .. pick {"x", "y"}
end
local block
-- changes that a loop sees only as a call of a C function: 'pcall(fs[i])'
local changes = {
  "G[2], G[3] = G[3], G[2]", "W.g = {G[2], G[1], G[1], G[4], G[5], G[6]}", "W = {g = G, os = OS, k = 2, v = W.v}",
  "OS[3].w = {1, 2, 3, 4, 5, 6}", "G[2] = {0.5, 1, 2, 3, 4, 5}", "G[1][7] = 3", "OS[2] = vec(1, 1); OS[2].w = G[4]; OS[2].next = OS[1]",
  "for i = 1, 6 do G[i][2] = 'z' end", "G[3][3] = nil", "OS[4].x = nil", "for i = 1, 6 do OS[i].n = 0.5 end", "for i = 1, 6 do OS[i] = {x = i, y = 1, w = G[i], next = OS[1], n = 0} end",
  "for i = 1, 6 do setmetatable(OS[i], nil) end", "for i = 1, 6 do setmetatable(OS[i], {__index = {len = function () return 2 end, g = G, x = 9}}) end", "OS[1].next = 5", "for i = 1, 6 do OS[i].next = nil end",
  "if p then setmetatable(p, nil) end", "if p then setmetatable(p, {__index = V, __add = V.__sub, __sub = V.__add, __mul = V.__mul}) end", "if p then p.x = nil end", "if q then q.x = 1 end", "if q then q.z = 1; q.w = 2 end",
  "if o then o.w = G[2]; o.x = 3 end", "if o then setmetatable(o, {__index = V}); o.step = V.len end", "if row then row[1] = {}; row[2] = false end", "if row then for i = 1, 40 do row[i] = i end end",
  "V.__add = nil", "V.__add = {}; V.__add = V.__sub", "V.__add = setmetatable({}, {__call = function (_, a) return a end})", "V.__index = nil; V.__index = V", "V.__unm = V.__add", "V.__lt = function () return true end", "V.__lt = function (a, b) return a.y end", "V.__le = function (a, b) return nil end", "V.__eq = function () return 1 end", "V.__eq = nil", "V.__lt = function (a, ...) return select('#', ...) > 1 end", "V.__le = function (a, b) if co then yield(a.x) end return b.x end", "V.__lt = function (a, b) up = a.x; collectgarbage('step'); return a.x + 1 < b.x end",
  "V.a1 = 1; V.a2 = 2; V.a3 = 3; V.a4 = 4; V.a5 = 5; V.a6 = 6; V.a7 = 7; V.a8 = 8", "setmetatable(V, {__index = {g = G, z = 1}})", "V.__add = coroutine.wrap(function (a, b) while true do coroutine.yield(b) end end)",
  "h1 = coroutine.wrap(function (a, b) while true do a = coroutine.yield(a, 2) end end)", "cut = function (x) return 2 end", "cut = tonumber", "setmetatable(G, {__index = function () return {1, 2, 3, 4, 5, 6} end}); G[2] = nil", "for i = 1, 6 do OS[i].z = i end",
  "for i = 1, 6 do G[i] = {i, i, i, 0.5, i, i} end", "G[1] = setmetatable({}, {__index = function (t, k) return k end})",
  "V.__add = function (a, b) return vec(a.x - b.x, 1) end", "V.__index = {len = function () return 7 end, step = V.step, x = 1, y = 2, n = 3}",
  "V.__index = function (t, k) return rawget(V, k) or 4 end", "V.__newindex = function (t, k, v) rawset(t, k, 1) end", "V.__sub = nil; V.__sub = V.__add",
  "for i = 1, 6 do setmetatable(G[i], {__index = function (t, k) return k end}) end", "V.n = 5; for i = 1, 6 do OS[i].n = nil end",
  "OS[1].x = {}", "V.len = function (s) return s.y end", "V.step = function (s, d, ...) return ... end", "V.__mul = function (a, k, ...) return vec(k, select('#', ...)) end",
  "vec = function (x, y) return setmetatable({x = y, y = x}, V) end", "getmetatable(P).__index = {x = 2}",
  "h1 = function (...) return select('#', ...) end", "h2 = function (a, ...) return ... end", "h1, h2 = h2, h1", "it1 = it2", "it2 = function (t, n) return function (s, c) if c < 3 then return c + 1, 9 end end, t, 0 end",
  "up = 0.5; sub = 3", "up = nil; up = 2", "collectgarbage()", "collectgarbage(); collectgarbage()", "collectgarbage('step')",
  "table.insert = function (t, v) rawset(t, #t + 1, 7) end", "table.remove = function (t) return 5 end", "insert, remove = function () end, function () return 1 end",
  "if W.l then for i = 1, #W.l do W.l[i] = i end end", "W.l = setmetatable({1, 2}, {__index = function () return 4 end, __newindex = function (t, k, v) rawset(t, k, 2) end, __len = function () return 2 end})", "W.l = {1, 2.5, 3}", "V.__metatable = 'm'", "rawget = function () return 3 end", "rawset = function (t, k, v) t[k] = 1 end", "getmetatable = function () return V end", "next = function () return 2 end",
  "math.type = function () return 'float' end", "tostring = function () return '12' end", "table.unpack = function (t, i) return i, 1 end", "setmetatable(row or {}, {__index = V, __len = function () return 3 end})", "for i = 1, 6 do G[i] = setmetatable({1, 2, 3, 4, 5, 6}, {__newindex = function () end}) end",
  "debug.sethook(function (e) log = e; debug.sethook() end, 'r')", "debug.sethook(function (e, l) log = look(2); debug.sethook() end, 'l')",
  "debug.sethook(function (e) log = look(2); debug.sethook() end, 'c')", "debug.sethook(function (e) log = look(2); debug.sethook() end, '', 7)",
  "log = look(3)", "if co then yield(1, 2) end"}
local fits = {"[GW]", "[GW]", "h[12]", "it[12]", "V", "OS", "insert", "[rmut][a-z]*[wptm][a-z]*", "[OPV]"}
local function change (theme)
  local c
  repeat c = pick(changes) until R(3) == 1 or c:find(fits[theme]) or (theme == 8 and c:find("metatable")) or (theme == 7 and c:find("W.l"))
  return c
end
local themes = {}
-- each body has a theme, from which two of three statements are
local theme
local tx = {
 function () local r = R(4); return r == 1 and "a = cut(a + G[" .. pick {"k", "j"} .. "][j])" or r == 2 and "b = cut(b + W.g[k][j])" or r == 3 and "G[k][j] = cut(G[j][k] + 1)" or "a = cut(a + o.w[j] * W.k)" end,
 function () return pick {"G[k], G[j] = G[j], G[k]", "W.g[j] = row", "o.w = G[j]", "W.g = G", "W = {g = G, os = OS, k = W.k + 1, v = p}", "OS[j] = o", "G[j] = {a, b, c, 1, 2, 3}", "o = OS[j]", "row = o.w", "G[1], G[2] = G[2], G[1]",
   "V.g = G; b = cut(o.g[k][j])", "o.g = W.g; V.g = G", "G[j][k] = G[k][j]", "rawset(W, 'g', {row, row, row, G[1], G[2], G[3]})"} .. "; a = cut(a + " .. pick {"G[k][j]", "W.g[k][j]", "W.g[j][k]", "o.w[j]", "W.os[k].x", "G[1][j]"} .. ")" end,
 function () return pick {"a, b = h1(a, b)", "a, b = h2(b, a, c)", "a = select('#', h1(i, a, b))", "a, b, c = h2(i, 1, a, b); c = c or 1", "p:step(a)", "q:step(b, 1)", "a = cut(h3(a, i, b))"} .. "; a = cut(a); b = cut(b); c = cut(c)" end,
 function () return "for k, x in it" .. R(2) .. "(" .. pick {"row", "G[2]", "o.w"} .. ", 4) do " .. pick {"a = cut(a + cut(x))", "b = cut(x)", "c = k; o.x = cut(o.x + cut(x))", "p = p + q; p.x = cut(p.x)", "a = cut(h1(a, x))"} .. " end" end,
 function () return pick {"p = p + q", "p = (p - q) * 0.5 + p", "local t = {x = a, y = i}; a = t.x + t.y", "local t = p + vec(i, 1); b = t.x; c = t.y", "a = cut((p + q - p):len())", "if (p + q).x < 3 then p = q - p end", "p = -p + q",
   "local t = {i, a}; b = t[1] + t[2]", "if p < q then a = i end", "if p <= q then a = i else b = i end", "if p == q then c = 1 end", "a = (p < q and q > p) and 1 or 2", "if not (p <= o) then b = a end", "if vec(a, 1) < vec(b, 2) then c = 2 end", "while p < q do p.x = p.x + 5; if p.x > 100 then break end end", "if p ~= vec(p.x, 2) then b = 3 end", "c = p == o and 1 or 2", "p, q = q, p + q", "local t = vec(a, 1); t.x = t.x + 1; a = t.x + t.y",
   "local t = {x = a}; t.t = t; b = t.t.t.x", "local t = {a, b, c}; t[k] = i; c = t[2]", "local t = {x = a, y = b}; t.x = nil; c = t.x or 2", "local t; if i % 3 == 0 then t = {x = a} else t = {x = b, y = 1} end; c = t.x",
   "local t = {x = a}; if i % 5 == 0 then t.z = b; t.w = c; t.v = 1 end; b = (t.z or 1) + t.x", "local t = {}; t.x = a; local f = function () t.x = t.x + 1; return t.x end; b = f() + t.x",
   "local t = setmetatable({y = a}, {__index = {x = b}}); c = t.x + t.y", "local t = vec(a, b); setmetatable(t, nil); b = t.x; c = #{t.y, t, a}", "local t = {x = a, y = vec(b, i)}; collectgarbage('step'); b = t.y.x + t.x",
   "local t = {vec(i, a), vec(b, 1)}; if i % 9 == 0 then keep = t[2] end; a = t[1].x + t[2].y", "keep = vec(a, i); b = keep.y; keep.x = b", "p = vec(p.y, q.x); q = i % 4 == 1 and p or q", "local t = {x = i}; for j = 1, 3 do t = {x = t.x + 1, p = t} end; b = t.x + t.p.x",
   "local t = {a, nil, b}; c = #t; t[2] = 1; b = t[2]", "local s, t = 0, {a, b, i}; for j, x in ipairs(t) do s = s + x end; b = s", "local t = {h1(a, b)}; b = t[1]; c = #t"} .. "; p.x = cut(p.x); p.y = cut(p.y); q.x = cut(q.x); a = cut(a); b = cut(b); c = cut(c)" end,
 -- lists that grow and shrink without a call of C
 function () return pick {"table.insert(l, a)", "table.insert(l, i)", "table.insert(l, 0.5)", "insert(l, b)", "insert(l, l[1])", "l[#l + 1] = c", "table.insert(l, 1, a)", "table.insert(l, (h1(a, b)))", "insert(l, 1); insert(l, 2.5)", "table.insert(row, i); row[#row] = nil",
   "a = table.remove(l) or 1", "remove(l)", "b = remove(l) or b", "table.remove(l, 1)", "c = l[#l]", "for j = 1, #l do a = a + l[j] end", "for j = 1, #l do l[j] = l[j] + 0.5; if j == 3 then insert(l, i) end end", "for j = 1, #l do a = a + l[j]; if j == 2 then remove(l) end; if not l[j + 1] then break end end",
   "for j = 1, #l - 1 do l[j] = l[j + 1] end",
   "for j = 1, #l do a = a + l[j]; remove(l); insert(l, j) end", "for j = 1, #l do a = a + l[j]; remove(l); insert(l, j * 0.5) end", "for j = 1, #l do remove(l); insert(l, i); a = a + l[j] * 0.5 end", "for j = 1, 8 do a = a + (l[j] or 1); insert(l, j % 3 == 0 and j or 0.5) end",
   "for j = 1, #l do local x = remove(l); insert(l, 1, x) end; c = l[1] or 0", "for j = 1, 9 do insert(l, j + 0.5) end; for j = 1, #l do a = a + l[j]; remove(l); table.insert(l, j) end", "for _, x in ipairs(l) do a = a + x end", "l = {a, b, 1.5}", "l = {}", "l = W.l", "W.l = l", "insert(W.l, a); b = #W.l", "insert(l, p.x); p.y = remove(l)", "local m = l; insert(m, i); a = l[#l]", "local m = {a}; insert(m, i); b = m[1] + m[2]; remove(m); c = #m"}
   .. "; if #l > 30 then for j = 1, 25 do remove(l) end end; a = cut(a); b = cut(b); c = cut(c)" end,
 -- other builtins, on tables a region keeps or does not create
 function () return pick {"rawset(row, k, a)", "rawset(o, 'x', cut(b))", "local t = {x = a}; rawset(t, 'x', i); b = t.x", "local t = {x = a, y = 1}; b = rawget(t, 'x') + t.y", "local t = {x = a}; rawset(t, 'z', b); c = t.z", "a = rawget(row, k) or 1", "b = rawget(o, 'x') or rawget(o, 'zz') or 2",
   "local t = {a, b}; rawset(t, 3, i); c = #t; b = t[3]", "local t = {x = a}; local k, v = next(t); b = v", "a = next(row) or 3", "local t = {}; c = next(t) == nil and 1 or 2", "if getmetatable(p) == V then a = i end", "local t = setmetatable({x = a}, V); if getmetatable(t) == V then b = t.x end", "local t = {a}; if getmetatable(t) then b = 9 end; c = t[1]",
   "if rawequal(o, OS[1]) then a = 1 end", "local t = {a}; if rawequal(t, t) then b = t[1] end", "c = rawlen(row)", "local t = {a, 1}; c = rawlen(t)", "c = select('#', a, b, nil)", "a = select(2, i, b, c)", "a = tonumber(tostring(i))", "b = tonumber(b)", "a = math.tointeger(i * 1.0) or 0", "if math.type(a) == 'float' then b = 1 else b = 2.5 end",
   "c = math.fmod(i, 7)", "c = math.ult(i, k) and 1 or 2", "b = math.fmod(b, 3.5)", "G[k][j] = rawget(G[j], k)", "rawset(G, k, row); a = G[k][j]", "rawset(W, 'g', G); a = W.g[k][j]", "a = #tostring(a)", "a = ('x' .. i):len() + ('abc'):byte(k % 3 + 1)", "a = #(i .. ',' .. b)", "if type(rawget(row, k)) == 'number' then a = row[k] end",
   "rawset(V, 'n', i); a = o.n", "rawset(V, 'g', G); a = V.g[k][j]", "a = i // 0.5 % 7", "a, b, c = table.unpack(l); a = a or 1; b = b or 2; c = c or 3", "a = cut(h1(table.unpack(row)))", "a, b = h2(i, table.unpack(l))", "c = select('#', table.unpack(row, 2, k))", "local t = {table.unpack(row)}; a = #t; b = t[k]",
   "a = select('#', table.unpack(l, 1, k)); b = (table.unpack(o.w, k, k))", "a, b = table.unpack({i, a, b}, 2)", "a = max(table.unpack(l, 1, 1), 2)", "local t = {x = a}; t[1] = b; a, b = table.unpack(t)", "a = #{table.unpack(l, -1, k)}", "a, b = table.unpack(p); a = i; b = c", "a = b % 3.5; b = i % 0.75"} .. "; a = cut(a); b = cut(b); c = cut(c)" end,
 function () return pick {"o.x = cut(o.x + 1)", "o.n = i", "o = o.next", "a = cut(o.next.x)", "a = cut(a + o:len())", "b = OS[i % 6 + 1].x", "a = cut(P.x)", "P.y = a", "a = cut(a + W.v.x)", "o.next.y = b"} .. "; b = cut(b)" end}
local function rare () return "if i == " .. pick {"at", "at", "at + 1", "at - 3"} .. " then " end
local function stat (d, inloop)
  if R(3) > 1 then
    if theme <= 2 and d < 2 then w("for j = 1, ", pick {"6", "#row", "5"}, " do ", tx[theme](), "; ", R(3) == 1 and "if j == 2 then pcall(fs[i]) end" or "", " end")
    else w("do ", tx[theme](), " end") end
    return
  end
  local r = R(38)
  if r <= 9 then w(pick {"a", "b", "c"}, " = cut(", num(0), ")")
  elseif r == 10 then w("G[", int(), "][", int(), "] = cut(", num(0), ")")
  elseif r == 11 then w("row[", int(), "] = cut(", num(0), ")")
  elseif r == 12 then w("W.g[", int(), "][", int(), "] = cut(", num(1), ")")
  elseif r == 13 then w("o.w[", int(), "] = cut(o.w[", int(), "] + ", num(1), ")")
  elseif r == 14 then w("o.", pick {"x", "y", "n"}, " = cut(", num(0), ")")
  elseif r == 15 then w(vname(), " = ", pick {"p + q", "q - p", "vec(a, b)", "vec(i, 1) * 2", "-p", "o", "q", "OS[" .. int() .. "]", "setmetatable({x = a, y = c}, V)"}, "; ",
                       R(2) == 1 and "p.x = cut(p.x); p.y = cut(p.y)" or "")
  elseif r == 16 then w("row = ", pick {"G", "W.g"}, "[", int(), "]")
  elseif r == 17 then w("o = ", pick {"OS[" .. int() .. "]", "o.next", "W.os[" .. int() .. "]"})
  elseif r == 18 then w("local s", R(9), " = ", num(0))
  elseif r == 19 then w("do local t = {x = a, y = {b}}; ", pick {"b = t.y[1]", "if i % 17 == 3 then keep = t end", "t.z = c; c = t.z", "t.x = t.x + 1; a = cut(t.x)"}, " end")
  elseif r == 20 then w("a, b = cut(", num(1), "), cut(", num(1), ")")
  elseif r == 21 then w("do local x, y, z = h", R(NF), "(", num(1), ", b", pick {"", ", a, c", ", ..."}, "); a = cut(x); b = cut(y) end")
  elseif r == 22 then w("p:step(", num(1), ")")
  elseif r == 23 then w("P.y = ", num(1))
  elseif r <= 25 and d < 2 then
    w("if ", num(1), pick {" < ", " > ", " <= ", " == "}, num(1), " then"); block(d + 1, inloop, R(1, 2))
    if R(2) == 1 then w("else"); block(d + 1, inloop, R(1, 2)) end
    w("end")
  elseif r <= 28 and d < 2 then
    w("for j = 1, ", pick {"6", "6", "5", "#row"}, " do")
    block(d + 1, true, R(1, 3)); w("end")
  elseif r <= 30 and d < 2 then
    w("for k, x in it", R(NI), "(", pick {"row", "G[" .. int() .. "]", "W.g[1]"}, ", ", pick {"4", "i % 5"}, ") do")
    ind = ind .. "  "; w(pick {"a = cut(x)", "b = cut(b + cut(x))", "c = k"}); ind = ind:sub(3)
    block(d + 1, true, R(1, 2)); w("end")
  elseif r == 31 and inloop then w("if ", num(1), " > ", R(2, 30), " then break end")
  elseif r == 32 then w("if co and i % ", R(3, 11), " == 0 then yield(a, b) end")
  elseif r == 33 then w("if i % ", R(7, 40), " == 0 then collectgarbage(", pick {"'step'", "", "'step', 5"}, ") end")
  elseif r == 34 then w(rare(), pick {
      "G[2], G[3] = G[3], G[2]", "W.g = {G[2], G[1], G[1], G[4], G[5], G[6]}", "W = {g = G, os = OS, k = 2, v = p}",
      "o.w = {1, 2, 3, 4, 5, 6}", "G[" .. R(6) .. "] = {0.5, 1, 2, 3, 4, 5}", "G[1][7] = 3", "OS[2] = vec(1, 1); OS[2].w = row; OS[2].next = o",
      "row[2] = 'z'", "row[3] = nil", "o.x = nil", "G[4] = nil"}, " end")
  elseif r == 35 then w(rare(), pick {
      "V.__add = function (a, b) return vec(a.x - b.x, 1) end", "V.__index = {len = function () return 7 end, step = V.step, x = 1, y = 2}",
      "setmetatable(G, {__index = function () return row end})", "setmetatable(row, {__index = function (t, k) return k end})",
      "setmetatable(OS[1], {__index = V, __newindex = rawset, __add = V.__sub, __sub = V.__add, __mul = V.__mul, __unm = V.__unm, __lt = V.__lt, __eq = V.__eq})",
      "getmetatable(P).__index = {x = 2}", "V.len = function (s) return s.y end", "vec = function (x, y) return setmetatable({x = y, y = x}, V) end",
      "setmetatable(p, nil); p = vec(1, 1)", "h1 = function (...) return select('#', ...) end"}, " end")
  elseif r == 36 then w(rare(), pick {
      "error('e' .. i)", "local z = nil + a", "log = look(1)", "error({x = i})", "local z = row.x.y", "return a, b, c", "local z <close> = setmetatable({}, {__close = function () up = i end})"}, " end")
  elseif r == 37 then w("if i % ", R(20, 50), " == 7 then log = look(1) end")
  else w("if i % ", R(9, 30), " == 5 then keepf = function () return a, row end end") end
end
function block (d, inloop, n)
  local save = ind
  ind = ind .. "  "
  for _ = 1, n do stat(d, inloop) end
  ind = save
end
local NB = R(2, 4)
for b = 1, NB do
  w("local function body", b, " (N, at, ...)")
  ind = "  "
  w("local a, b, c, j, k = 1, 2, 0.5, 1, 2")
  w("local p, q, o, row = vec(1, 2), vec(0.5, 1), OS[1], G[1]")
  w("local keep, keepf, l = nil, nil, ", pick {"{}", "W.l", "{1, 2, 3}", "{0.5, 1.5}"})
  w(R(4) == 1 and "local i = 0; while i < N do i = i + 1" or "for i = 1, N do")
  theme = R(#tx); themes[b] = theme
  w("  k = i % 6 + 1; row = G[k] or row")
  block(0, false, R(1, 3))
  w(R(2) == 1 and "  pcall(fs[i])" or "  pcall(fs[i], p, q, o, row)")
  block(0, false, R(1, 3))
  ind = ind .. "  "
  w("if i % 20 == 0 then print(i, a, b, c, show(p), show(q), show(row[1]), up, sub, log, keep and keep.x) end")
  ind = ind:sub(3)
  w("end")
  w("return a, b, c, show(p.x), show(o.x), keepf and keepf()")
  ind = ""
  w("end")
end
w("local function dump () local r = {}; for i = 1, 6 do for j = 1, 7 do r[#r + 1] = G[i] and show(rawget(G[i], j)) end end; for i = 1, 6 do r[#r + 1] = show(rawget(OS[i], 'x')) end; return table.concat(r, ' ') end")
w("local V0 = {}; for k, v in pairs(V) do V0[k] = v end")
w("local vec0, h10, h20, i10, i20, cut0 = vec, h1, h2, it1, it2, cut")
w("local function msgh (m) return show(m) .. ' | ' .. tostring(log) end")
w("local LIB, insert0, remove0, mtype0, unpack0 = {rawget = rawget, rawset = rawset, getmetatable = getmetatable, setmetatable = setmetatable, next = next, tostring = tostring}, table.insert, table.remove, math.type, table.unpack")
w("local function reset () for k in pairs(V) do V[k] = nil end; for k, v in pairs(V0) do V[k] = v end; vec, h1, h2, it1, it2, cut = vec0, h10, h20, i10, i20, cut0; V.__metatable = nil; setmetatable(V, nil); debug.sethook(); for k, v in pairs(LIB) do _G[k] = v end; table.unpack = unpack0; table.insert, table.remove, math.type, insert, remove = insert0, remove0, mtype0, insert0, remove0; getmetatable(P).__index = function (t, k) up = cut(up + 1); return k == 'x' and up or nil end; G, OS, W = fresh(); log = nil end")
for b = 1, NB do
  w("for r = 1, 6 do")
  w("  reset(); up = r; co = false; for i = 1, 170 do fs[i] = nop end; ")
  for r = 2, 6 do  -- a run for each few changes
    for _ = 1, R(2) do w("  if r == ", r, " then fs[", R(5, 90), "] = function (p, q, o, row) ", change(themes[b]), " end end") end
  end
  w("  ", R(4) == 1 and "collectgarbage(r % 2 == 0 and 'generational' or 'incremental')" or "")
  w("  print(r, select(2, xpcall(body", b, ", function (m) return show(m) .. ' ' .. tostring(log) end, ", R(60, 160), ", r > 2 and ", R(20, 100), " or 0, 'x', r)))")
  w("  print(dump())")
  if R(3) == 1 then
    local m = pick {"l", "c", "r", "cr", ""}
    w("  if r >= 3 then local n = 0; reset(); debug.sethook(function (e, l) n = n + 1; local f = debug.getinfo(2, 'f'); if f.func == body", b,
      " and n % 37 == 0 then log = look(2) end end, '", m, "'", m == "" and ", " .. R(3, 50) or "", ")")
    w("    local ok, m = pcall(body", b, ", 70, 0); debug.sethook(); print(ok, show(m), n, log) end")
  end
  w("  reset(); co = true")
  w("  local f = coroutine.wrap(function (...) return 'end', pcall(...) end)")
  w("  local n, t = 0, table.pack(f(body", b, ", 90, r > 2 and 50 or 0, 1))")
  w("  while t[1] ~= 'end' and n < 500 do n = n + 1; if n % 40 == 0 then print(show(t[1]), show(t[2])) end; t = table.pack(f()) end")
  w("  for i = 1, t.n do t[i] = show(t[i]) end; print(n, table.concat(t, ' '))")
  w("end")
end
io.write(table.concat(out))
