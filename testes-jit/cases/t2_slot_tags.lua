-- tier 2: integers without a register in slots that held something else before:
-- the limit of a loop that did not run, tables, strings, floats; variables
-- changed by debug.setlocal, seen by hooks, over yields
-- may crash: with lua_assert on, where stock itself does not allow a float index
local function show(...) local t = table.pack(...) for i = 1, t.n do t[i] = (math.type(t[i]) or type(t[i])) .. ":" .. tostring(t[i]) end print(table.concat(t, " ")) end
local mi, ma = math.mininteger, math.maxinteger
local function live(tag) local t = {tag} for i = 1, 100 do local n, v = debug.getlocal(2, i) if not n then break end if n ~= "(temporary)" and n ~= "(C temporary)" then t[#t+1] = n .. "=" .. (math.type(v) or type(v)) .. ":" .. (type(v) == "number" and tostring(v) or "") end end print(table.concat(t, " ")) end
local function setl(name, v) for i = 1, 100 do local n = debug.getlocal(2, i) if not n then break end if n == name then debug.setlocal(2, i, v) end end end
-- zero-trip loops leave a float limit; their slots are then integers
local function zt(n, lim, a, b, c, d, e, f)
  local s = 0
  for i = 1, n do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    for j = 3, lim do s = s + j end
    do local x, y, z, w = a ~ i, b + i, c ~ i, d + i; s = s + x ~ y + z ~ w
      if i % 16 == 5 then live("zt") end
      if i % 16 == 7 then collectgarbage() end
      s = s ~ x + y ~ z + w end
  end
  return s, a, b, c, d, e, f
end
for _, l in ipairs{2, 2.5, 1.5, 4, 5.0, -math.huge, 0/0, 2.5} do show(zt(50, l, 1, 2, 3, 4, 5, 6)) end
-- tables, strings, nil, then integers in one slot
local function mixs(n, a, b, c, d, e, f)
  local s = 0
  for i = 1, n do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    do local t = {i}; s = s + t[1] end
    do local x = a ~ i; s = s ~ x; if i % 11 == 3 then collectgarbage("step") live("m") end s = s + x end
    do local t = i % 3 == 0 and "k" .. i or nil; s = s + (t and #t or 0) end
    do local x, y = b + i; s = s ~ x; if i % 11 == 4 then collectgarbage() live("m2") end x = x + 1; y = x ~ 3; s = s + y end
    do local t <const> = i / 2; s = s ~ t // 1 | 0 end
    do local x = c - i; s = s + x; s = s ~ x end
  end
  return s, a, b, c, d, e, f
end
for i = 1, 4 do show(mixs(60, i, 2, 3, 4, 5, 6)) end
-- index and variables changed from outside
local function chg(n, st, v, w, a, b, c, d, e, f)
  local s, k = 0, 0
  for i = 1, n, st do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    a = a ~ e; b = b + f; c = c ~ a; d = d + b; e = e ~ c; f = f + d
    k = k + 1
    if k == 9 then setl("i", v); setl("c", w); setl("s", w) end
    if k == 30 then break end
    s = s + (i // 1); if k % 5 == 0 then live("chg") end
  end
  return s, a, b, c, d, e, f
end
for r = 1, 3 do for _, v in ipairs{2, 5.0, 2.5} do for _, w in ipairs{3, 4.0, 1 << 40} do show(pcall(chg, 40, 1, v, w, 1, 2, 3, 4, 5, 6)) show(pcall(chg, 200, 7, v, w, 1, 2, 3, 4, 5, 6)) end end show(pcall(chg, 10, 1, "x", "y", 1, 2, 3, 4, 5, 6)) end
-- hooks around loops with slots
local cnt = 0
local function press(n, m, a, b, c, d, e, f)
  for i = n, m, -2 do for j = i, i + 3 do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    a = a ~ e; b = b + f; c = c ~ a; d = d + j; e = e ~ c; f = f + i
  end end
  return a, b, c, d, e, f
end
for _, m in ipairs{"", "l", "c", "r"} do for c = 1, 60, 7 do
  local log, k = {}, 0
  debug.sethook(function(e, l) k = k + 1; if k <= 25 then log[#log + 1] = e:sub(1, 2) .. (l or "") for i = 1, 20 do local n, v = debug.getlocal(2, i); if not n then break end if n:sub(1, 5) ~= "(temp" and n:sub(1,2) ~= "(C" then log[#log+1] = n .. "=" .. (type(v) == "number" and tostring(v) or type(v)) end end elseif k > 90 then debug.sethook() end end, m, c)
  local r = table.pack(press(30, 1, 1, 2, 3, 4, 5, 6)); debug.sethook()
  print(m, c, table.concat(log, " "), table.unpack(r)) end end
-- yields in the loop
local co = coroutine.wrap(function(...) local a, b, c, d, e, f = ...; for i = 1, 100 do a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a; if i % 7 == 0 then c = coroutine.yield(i, a, b, c, d, e, f) c = c | 0 end a = a ~ c; f = f + i end return a, b, c, d, e, f end)
show(co(1, 2, 3, 4, 5, 6)); for i = 1, 14 do show(co(i % 4 == 0 and i + 0.0 or i)) end
for _, t in ipairs{{ma - 2, ma, 1}, {mi, mi + 5, 2}, {mi + 1, mi, -1}, {ma, mi, mi}, {mi, ma, ma}, {0, 0, mi}, {5, 1, -1}, {1, 9, 3.0}, {ma - 1, math.huge, 1}, {1, 3, 0}} do show(pcall(press, t[1], t[1] < 0 and t[1] or ma - 1, 1, 2, 3, 4, 5, 6))
  show(pcall(function(x, y, z, a, b, c, d, e, f) for i = x, y, z do a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a; a = a ~ e; b = b + f end return a, b, c, d, e, f end, t[1], t[2], t[3], 1, 2, 3, 4, 5, 6)) end
