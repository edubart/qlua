-- string.find without special characters, char, rep, byte, reverse: fast versions
-- (ljit_r_lib.c), in both tiers, with every kind of argument
-- mutate: t1.lib.find.p t1.lib.find.i t1.lib.find.text t1.lib.find.end t1.lib.char.n t1.lib.char.int t1.lib.char.range t1.lib.rep.n t1.lib.rep.buf t1.lib.byte.i t1.lib.byte.j t1.lib.byte.many
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do
    local v = t[i]
    t[i] = type(v) == "string" and #v > 70 and #v .. v:sub(1, 9) .. v:sub(-9) or type(v) == "string" and ("%q"):format(v) or
           (tostring(v):gsub("^[%w_/.-]*lua:%d+: ", ""))
  end
  return t.n .. ":" .. table.concat(t, ",")
end
local mi, ma = math.mininteger, math.maxinteger
local S = {"", "a", "hello wide world", "aaaaab", "a.b%c[d]", "x\0y\0z", ("xy"):rep(300) .. "END", 12345, "\255\254 \200"}
local P = {"", "a", "o", "w", "wor", "world", "worldly", "aab", "ab", "\0", "\0z", "END", "yEND", ".", "%.", "[d]", "b%", "^h", "d$", "a*",
           "a-", "(a)", "34", 34, "l+", "e?", "\200", "#", "@", "^", "$", "%", "_", "\\", "]", ")", "!", "z"}
local I = {1, 2, -1, -3, 0, 6, 100, mi, ma, 2.0, "2", 1.5, "x"}
local function finds (s, p, i, pl)
  local a, b, c = s:find(p)
  local d, e = string.find(s, p, i)
  local f = string.find(s, p, i, pl)
  local g, h, j, k = string.find(s, p, 1, true)
  return a, b, c, d, e, f, g, h, j, k, s:find(p, i, pl)
end
local h, n = 0, 0
local function add (x)
  n = n + #x
  for k = 1, #x do h = (h * 31 + x:byte(k)) % 1000000007 end
end
local many = function (...) return ... end
for r = 1, 3 do
  for _, s in ipairs(S) do
    local s = type(s) == "number" and tostring(s) or s
    for _, p in ipairs(P) do
      add(show(pcall(finds, s, p, 1))); many(many(1))
      for k, i in ipairs(I) do
        local x = show(pcall(finds, s, p, i, k % 2 == 0)); many(many(1)); many(many(1))
        add(x)
        if r == 3 and k == 4 then print(s:sub(1, 20), p, x) end
      end
    end
  end
end
print(h, n)
-- the same place with text, then patterns, and results of a loop in registers
local function loop (n, s, p, t)
  local x, k = 0.5, 0
  for i = 1, n do
    local a, b = s:find(p, 1, true)
    if s:find("w") then k = k + a + b end
    if not s:find("nothing") then x = x * 0.5 + t[i % 3 + 1] end
    local c, d, e = s:byte(a, b)
    k = k + c + (d or 0) + (e or 0) + #("ab"):rep(i % 4) + #string.char(65, i % 256, 67) + #string.char(i % 256)
    if s:reverse():find(p, -4) then k = k + 1 end
  end
  return x, k
end
for i = 1, 3 do print(loop(2000 + i, "hello world", "wor", {1, 2, 3.5})) end
print(loop(500, "hello world", "w", {1, 2, 3.5}))
print(pcall(loop, 500, "hello world", "hello", {1, 2, 3.5}))
local function pat (n, s, p) local k = 0 for i = 1, n do local a, b = s:find(p) k = k + (a or 0) * 2 + (b or 0) end return k end
for _, p in ipairs {"wor", "o w", "w%a+", "l", "[xyz]", "d$", "wor"} do print(p, pat(1500, "hello world", p)) end

local C = {0, 65, 255, 256, -1, 65.0, "66", 1.5, "x", false, mi, 5e-324}
local function chars (a, b)
  return string.char(a), string.char(a, b), string.char(b, 66, a), string.char(), (string.char(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13,
    14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, a))
end
local function reps (s, k, sep) return s:rep(k), string.rep(s, k), s:rep(k, sep), (s:rep(3)), s:reverse(), s:upper(), s:lower() end
local function bytes (s, i, j)
  local a, b, c = s:byte(i, j)
  local d, e = string.byte(s, -2, -1)
  return a, b, c, d, e, select("#", s:byte(1, -1)), select("#", s:byte(i, j)), (s:byte(i, j)), s:byte()
end
for r = 1, 40 do
  local p = r == 40 and print or many
  for _, a in ipairs(C) do for _, b in ipairs(C) do p(show(pcall(chars, a, b))) many(many(1)) end end
  for _, s in ipairs {"", "a", "Ab", "x\0y", ("Q"):rep(400), ("Zz"):rep(512)} do
    for _, k in ipairs {0, 1, 2, 5, 40, 41, 512, 1024, 1025, -1, mi, 2.0, "3", 2.5} do p(show(pcall(reps, s, k, r % 2 == 0 and "," or nil))) many(many(1)) end
    for _, i in ipairs(I) do for _, j in ipairs(I) do
      if #s < 300 then p(show(pcall(bytes, s, i, j))) many(many(1)) end end end
  end
  p(show(pcall(string.rep, "ab", ma))); p(show(pcall(string.find, "a"))); p(show(pcall(string.find, nil, "a"))); p(show(pcall(string.char, nil)))
end
local codes, long = {}, ("byte"):rep(5000)
for i = 1, 240 do codes[i] = i end
for r = 1, 40 do
  local x, y = string.char(table.unpack(codes)), select("#", long:byte(1, -1))
  if r == 40 then print(#x, x:byte(-1), y) end
end
