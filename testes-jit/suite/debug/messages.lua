-- Error messages: the name and the kind of the variable, in every position an
-- instruction can find it, with the line, also after the code got compiled.
local L = dofile "../_lib.lua"
local up, upt, uf = nil, {}, {f = {}}
gn, gt = nil, {}
local function msg(f, ...) for _ = 1, 3 do pcall(f, ...) end return L.strip((select(2, pcall(f, ...)))) end
local t = {
  function(a) return a.x end, function(a) return a.x.y end, function(a) return a.b.c.d end, function(a) return up.x end, function(a) return up[1] end, function(a) return gn.x end, function(a) return gt.a.b end,
  function(a) return upt.a.b end, function(a) return upt[1][2] end, function(a) return upt["a"]["b c"] end, function(a) local k = "key"; return upt[k][k] end, function(a) local k = 5; return upt[k].z end,
  function(a) up.x = 1 end, function(a) gn.x = 1 end, function(a) upt.a.b = 1 end, function(a) a.x = 1 end, function(a) a[1] = 1 end, function(a) a[a] = 1 end, function(a) upt.x.y.z = a end,
  function(a) up() end, function(a) gn() end, function(a) gt.f() end, function(a) gt:f() end, function(a) uf.f.g() end, function(a) uf.f:g(1) end, function(a) a() end, function(a) a.b() end, function(a) (a or up)() end, function(a) return up() end, function(a) return gt.f(1) end, function(a) return gt:f(1) end,
  function(a) return a + 1 end, function(a) return 1 + a end, function(a) return a - up end, function(a) return up * 2 end, function(a) return gn / 2 end, function(a) return gt.x % 2 end, function(a) return 2 ^ gt.x end, function(a) return gt.x // gn end, function(a) return upt.a.z end,
  function(a) return a & 1 end, function(a) return 1 | a end, function(a) return 1.5 & 1 end, function(a) local f = 2.5; return f << 1 end, function(a) local f = 2 ^ 70; return 1 ~ f end, function(a) return gt.x >> 1 end, function(a) return ~gn end, function(a) local h = "1.5"; return h | 1 end,
  function(a) return -a end, function(a) return #a end, function(a) return #up end, function(a) return #gt.x end, function(a) return a .. "x" end, function(a) return "x" .. a end, function(a) return "x" .. gt.x .. "y" end, function(a) return 1 .. up end, function(a) return ("x"):rep(2) .. {} end,
  function(a) return a < 1 end, function(a) return 1 < a end, function(a) return a <= "x" end, function(a) return {} < {} end, function(a) return {} < 1 end, function(a) return a > 1 end, function(a) return print >= print end, function(a) return "a" < 1 end, function(a) return 1.5 >= "1" end, function(a) return true < false end,
  function(a) for i = a, 1 do end end, function(a) for i = 1, a do end end, function(a) for i = 1, 2, a do end end, function(a) for i = 1, 2, 0 do end end, function(a) for i = "1", 2 do end end, function(a) for i in a do end end, function(a) for i, v in next, a do end end,
  function(a) return 1 // 0 end, function(a) return 1 % 0 end, function(a) local z = 0; return 5 // z end, function(a) local z = 0; return 5 % z end, function(a) return math.tointeger(2 ^ 53) << 1.5 end,
  function(a) local x <close> = 5 end, function(a) local n = 1; n.x = 2 end, function(a) local s = "s"; s.x.y = 2 end, function(a) return ("s").x.y end, function(a) return (1).x end, function(a) local b = true; return b[1] end,
  function(a) local b, c, d = 1, a; return b + c + (d or 0) end, function(a) local t = {a = {}}; return t.a.b + 1 end, function(a) local t = {{}}; return t[1][2] + 1 end, function(a) local t, i = {{}}, 1; return t[i][i] + 1 end, function(a) local t, i = {}, 1; t[i] = t[i] + 1 end, function(a) gt.n = gt.n + 1 end, function(a) gn = gn + 1 end, function(a) up = up + 1 end,
  function(a) return math.floor(a) end, function(a) return math.floor({}) end, function(a) return ("x"):rep({}) end, function(a) return ("x"):bad() end, function(a) return string.rep() end, function(a) return setmetatable(a, {}) end, function(a) return ipairs(a) end, function(a) return tostring() end, function(a) return io.open({}) end, function(a) return string.char(-1) end,
  function(a) local function f() end; f().x = 1 end, function(a) return (function() end)() + 1 end, function(a) return ({}).x.y end, function(a) return ({f = 1}).f() end, function(a) local a1, a2, a3 = {}; a1.x[a2] = a3 end, function(...) local a, b = ...; return b.c end, function(...) return (...).x end,
  function(a) return a
    .x
    .y end, function(a)
    local x = 1 +
      up
    return x end, function(a) return print(
      1,
      gn.x) end, function(a)
    return gt.g(
      a) end,
}
for i, f in ipairs(t) do print(i, msg(f), msg(f, {}), msg(f, 1)) end
-- the same in a hot loop, where the bad value comes late
local function late(what, bad)
  local src = ([[local bad, N = ... local v, t, s, n = 1, {x = 1, y = {z = 2}, f = function(a) return a end, 1, 2, 3}, "s", 0
  for i = 1, N do
    if i == N then BAD end
    n = n + 1
    WHAT
  end]]):gsub("WHAT", function() return what end):gsub("BAD", function() return bad end)
  return (select(2, pcall(assert(load(src, "=late")), nil, 40)))
end
for _, w in ipairs{"n = n + v", "n = v * 2", "n = 2 - v", "n = n // v", "s = s .. v", "s = v .. s", "if v < n then n = 0 end", "if v <= 5 then n = 0 end", "n = -v + n", "n = v & 7", "n = n | v", "n = #v", "t[v] = i", "t[1] = v + t[1]", "for j = 1, v do n = j end"} do print(w, late(w, "v = bad"), late(w, "v = {}"), late(w, "v = 'str'"), late(w, "v = 2.5")) end
for _, w in ipairs{"n = n + t.x", "n = t.y.z", "t.y.z = i", "n = t.f(i)", "n = t[2] * 2", "t.x = t.x + 1", "n = n + t:f() and 1 or 0", "t.y.w = t.x", "n = t[i % 3 + 1] + 1", "n = math.abs(t.x)"} do print(w, late(w, "t.x = bad"), late(w, "t.y = bad"), late(w, "t.f = bad"), late(w, "t[2] = bad"), late(w, "t = bad"), late(w, "t = 5")) end
-- values that are not simple: chunk names in messages, no debug information
for _, n in ipairs{"=name", "@file.lua", "local x = 1", "\nfirst line empty", ("x"):rep(80), "@" .. ("/dir"):rep(30) .. "/f.lua", "=" .. ("n"):rep(100)} do print(select(2, pcall(load("\n\nlocal a = nil; a.b = 1", n)))) end
for _, s in ipairs{"local a; return a.b", "return x.y", "local a; a()", "local a = {} return a + 1", "for i = 1, 'x' do end", "return #5", "error 'msg'"} do local f = load(string.dump(load(s), true)); print(s, select(2, pcall(f))) end
