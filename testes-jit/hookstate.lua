-- testes-jit/hookstate.lua: run by the host asynchook (asynchook.c), also with
-- an asan build.  Signals set hooks at random moments of compiled loops; what a
-- hook sees must be a state between two instructions (three counters that
-- advance one after the other), also after it wrote a local ('mode' 1) or
-- stopped the loop with an error (2).  Must print "bad 0" and no WRONG or ERR.
local nh, bad, nerr, mode = 0, {}, 0, 0
local seenlines = {}
function onhook(ev, ld)
  local inside
  debug.sethook()
  nh = nh + 1
  for lv = 2, 12 do
    local i = debug.getinfo(lv, "Slf"); if not i then break end
    if i.what == "Lua" then
      local V = {}
      for k = 1, 60 do local n, v = debug.getlocal(lv, k); if not n then break end; if n:sub(1, 1) ~= "(" then V[n] = v end end
      if V.chk == 1 then inside = true -- p, q, r get the same steps one after the other; x = p * 0.5
        seenlines[i.currentline] = true
        local d1, d2 = V.p - V.q, V.q - V.r
        if not (d1 >= 0 and d1 <= 1 and d2 >= 0 and d2 <= 1 and math.type(V.p) == "integer" and math.type(V.x) == "float" and (V.x == V.p * 0.5 or V.x == (V.p - 1) * 0.5)) then
          bad[#bad + 1] = ("%s: %s %s %s %s"):format(i.currentline, V.p, V.q, V.r, V.x) end
      end
      if V.chk == 1 and mode == 1 then debug.setlocal(lv, 2, 1) end
    end
  end
  if inside and mode == 2 and nh % 3 == 0 then nerr = nerr + 1; error("int", 0) end
end
local function leaf(a) local b = a + 1; return b end
local ob = {n = 0}
local function f1(n) local chk, p, q, r, x = 1, 0, 0, 0, 0.0
  for i = 1, n do p = p + 1; x = p * 0.5; q = q + 1; r = r + 1 end return p + q + r + x end
local function f2(n) local chk, p, q, r, x = 1, 0, 0, 0, 0.0
  local i = 0
  while i < n do p = leaf(p); x = p * 0.5; q = leaf(q); r = leaf(r); i = i + 1 end return p + q + r + x end
local function f3(n) local chk, p, q, r, x = 1, 0, 0, 0, 0.0
  local t = {0, 0, 0}
  for i = 1, n // 8 do for j = 1, 8 do p = p + 1; x = p * 0.5; t[1] = p; q = q + 1; t[2] = {q}; r = r + 1; ob.n = r .. "" ; if j == 9 then break end end end return p + q + r + x end
local function f4(n) local chk, p, q, r, x = 1, 0, 0, 0, 0.0
  repeat p = p + 1 x = p * 0.5 local c = function() return q end; q = c() + 1; r = math.max(r + 1, 0) until p >= n return p + q + r + x end
local function f5(n) local chk, p, q, r, x = 1, 0, 0, 0, 0.0
  local a = {}; for i = 1, 50 do a[i] = i end
  for k = 1, n // 50 do for i, v in ipairs(a) do p = p + 1; x = p * 0.5; q = q + 1; r = r + (select("#", v)) end end return p + q + r + x end
local F = {f1, f2, f3, f4, f5}
local function go(us, ev, cnt)
  tick(us, ev, cnt)
  for rep = 1, 12 do for k, f in ipairs(F) do
    local ok, e = pcall(f, 40000)
    if ok then if e ~= 140000.0 then print("WRONG", k, e) end elseif e ~= "int" then print("ERR", k, e) end
  end end
  tick(0)
  debug.sethook()
end
for m = 0, 2 do mode = m; go(53, "l", 0); go(71, "", 1); go(97, "crl", 7); go(300, "l", 3); go(41, "c", 0); go(61, "", 20) end
print("bad", #bad, bad[1], bad[2]); io.stderr:write("hooks ", nh, " errors ", nerr, "\n")
