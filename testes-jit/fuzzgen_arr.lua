-- testes-jit/fuzzgen_arr.lua SEED [NSTMTS] > prog.lua
-- What a region keeps of an array between two turns of a counted loop: its
-- address ('ARRS', ljit_r_tr.c).  Hot loops of loads and stores by the index, dense in what
-- gives a name another table, a table another array (which frees the old one,
-- and its memory is used again at once), or an item another value, between two
-- of them: assignments, swaps, rows, inlined callees with names of their own,
-- metamethods, coroutines that resize while the loop is suspended, hooks,
-- debug.setlocal of table, step and index, other names of one table, keys
-- that are floats or counted apart.  Few of these per loop, or no fact
-- lives long enough.  Prints all values bit for bit.
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local function maybe (n, s) return R(n) == 1 and s or "" end
local T = {"a", "a", "a", "b", "b", "c", "d"}
local danger                   -- how many rare things this loop may have
local ix = "i"
local flts = {"s", "x", "y"}
local press = R(3) == 1        -- more floats than registers

local function key () return ix .. pick{"", "", "", "", "", "", " + 1", " - 1", " - 2"} end
local function item () return pick(T) .. "[" .. key() .. "]" end
local function val ()
  return pick{item, item, function () return pick(flts) end, function () return "0.5" end,
              function () return item() .. " * 0.25" end,
              function () return "get(" .. pick(T) .. ", " .. ix .. ")" end}()
end
local function flt ()    -- (never an integer)
  return pick{"s", "x", "y"} .. " * 0.5 + " .. val() .. maybe(3, " * 0.125 - " .. val())
end
-- when: seldom, always after some call, by the turn
local function when ()
  return pick{"if i == at then ", "if i == at then ", "if i == at then ", "if i % 4 == 1 then ",
              "if late and i > 2 then ", "if late and i == at then ", "if s > 40 then ", "if i % 2 == 0 then ", "if i % 3 == 0 then "}
end
local clean                    -- and no store of what is not a float
local pure                     -- nothing in the loop that a region calls: only
                               -- such loops know the items of arrays
local function rare ()
  local t, u = pick(T), pick(T)
  if clean then return pick{
    t .. " = " .. u, t .. " = " .. u, t .. ", " .. u .. " = " .. u .. ", " .. t, t .. ", " .. u .. " = " .. u .. ", " .. t,
    "local q = " .. t .. "; " .. t .. " = " .. u .. "; s = s + " .. t .. "[i]; " .. u .. " = q; q[i] = s; s = s - " .. u .. "[i]",
    "n1(" .. t .. ", " .. u .. ", i)", t .. "[" .. pick{"k", "i * 1.0", "k + 0.0", "i - 1.0", "i - 1"} .. "] = " .. pick{"0.75", "s", "x"},
    "k = k + 1; " .. t .. "[k] = s", t .. " = sel(" .. t .. ", " .. u .. ", i)", "goto cont", "s = s + add(" .. t .. ", " .. u .. ", i)",
    "local w = " .. t .. "; s = s + w[i]; w = " .. u .. "; w[i] = s; s = s * 0.5 + w[i]", t .. ".y = s", t .. " = m[1]"} end
  if pure then return pick{
    t .. " = " .. u, t .. " = " .. u, t .. " = " .. u, t .. ", " .. u .. " = " .. u .. ", " .. t,
    t .. ", " .. u .. " = " .. u .. ", " .. t, "local q = " .. t .. "; " .. t .. " = " .. u .. "; " .. u .. " = q; q[i] = 0.25",
    t .. " = m[" .. pick{"1", "2", "4", "3"} .. "]", "u1 = " .. t, t .. " = u1", t .. ", u1 = u1, " .. t,
    t .. "[n + " .. R(3) .. "] = 1.5", "s = s + #MM", "s = s + MM.zz", "MM.zy = i",
    t .. "[" .. key() .. "] = " .. pick{"1", "i", "'3'", "nil", "7.5", "s"},
    t .. "[" .. pick{"1", "n", "k", "i * 1.0", "k + 0.0", "i - 1.0"} .. "] = " .. pick{"0.75", "s", "x"},
    "put(" .. t .. ", " .. key() .. ", " .. pick{"s", "0.75", "1"} .. ")",
    t .. ".x = i", t .. ".y = s", t .. "[ks] = s", "o.x = " .. t .. "; " .. u .. " = o.x",
    "k = k + 1; " .. t .. "[k] = s", "n1(" .. t .. ", " .. u .. ", i)",
    "local q = " .. t .. "; local w = q; q = " .. u .. "; s = s + w[i] - q[i]; w[i] = 0.75; q[i] = s",
    t .. " = sel(" .. t .. ", " .. u .. ", i)", "goto cont"} end
  local e = pick{
    t .. " = " .. u, t .. " = " .. u, t .. ", " .. u .. " = " .. u .. ", " .. t,
    t .. " = m[" .. pick{"1", "2", "r % 4 + 1", "i % 4 + 1"} .. "]",
    "u1 = " .. t, t .. " = u1", t .. ", u1 = u1, " .. t,
    "grow(" .. t .. ", n)", "grow(" .. t .. ", n)", "shrink(" .. t .. ", n)",
    t .. "[n + " .. R(3) .. "] = 1.5", "for q = n + 1, n + " .. R(40) .. " do " .. t .. "[q] = q * 0.5 end",
    "s = s + #MM", "s = s + MM.zz", "MM.zy = i", "s = MM + s", "yield(" .. t .. ")",
    t .. "[" .. key() .. "] = " .. pick{"1", "i", "'3'", "nil", "7.5"},
    t .. "[" .. pick{"1", "n", "k", "at", "i * 1.0", "k + 0.0"} .. "] = " .. pick{"0.75", "s", "x"},
    "put(" .. t .. ", " .. key() .. ", " .. pick{"s", "0.75", "1"} .. ")",
    t .. ".x = i", t .. "[ks] = s", "o.x = " .. t .. "; " .. u .. " = o.x",
    "ev(i)", "hook(" .. R(12) .. ")", "collectgarbage('step')", "break", "goto cont",
    "local q = " .. t .. "; " .. t .. " = " .. u .. "; " .. u .. " = q; q[i] = 0.25",
    "k = k + 1; " .. t .. "[k] = s", "rawset(" .. t .. ", n + 2, 0.5)",
    "table.insert(" .. t .. ", 0.5)", t .. " = copy(" .. t .. ")",
    "n1(" .. t .. ", " .. u .. ", i)", "swp()"}
  return e
end
local function common ()
  local r = R(16)
  if r <= 4 then return pick(flts) .. " = " .. flt() end
  if r <= 7 then return pick(T) .. "[" .. key() .. "] = " .. flt() end
  if r <= 10 then return pick(T) .. "[i] = " .. flt() end
  if r == 11 then return "local w = " .. pick(T) .. "; s = s + w[i]; w[i] = " .. flt() end
  if r == 12 then return "s = s + add(" .. pick(T) .. ", " .. pick(T) .. ", i)" end
  if r == 13 then return "put(" .. pick(T) .. ", i, " .. pick(flts) .. ")" end
  if clean and r == 14 then return "x = sin(x)" end
  if r == 14 then return "x = " .. pick{"sin(x)", "max(x, " .. item() .. ")", "sqrt(y * y)", "x % 7.0", "-x"} end
  if r == 15 then return "k = k + 1" end
  return "s = s + rec2(" .. pick(T) .. ", i, x)"
end
local function loop (lvl)
  local out = {}
  local n = 1 + R(5)
  danger = R(3) - 1; pure = R(4) > 1; clean = pure and R(3) > 1
  for _ = 1, n do
    local c = common()
    if R(6) == 1 then c = when() .. c .. " end" end
    out[#out + 1] = "do " .. c .. " end"
  end
  for _ = 1, danger do
    local e = rare()
    table.insert(out, R(#out + 1), "do " .. (R(8) == 1 and e ~= "break" and e or when() .. e .. " end") .. " end")
  end
  if clean then
    table.insert(out, 1, "s = s * 0.5 + " .. pick{"a[i] - b[i]", "a[i] + b[i] * c[i]", "b[i] - c[i] * 0.25"})
    out[#out + 1] = "s = s * 0.5 + " .. pick{"a[i] - b[i]", "b[i]", "c[i] * 0.25"}
  end
  if press then
    table.insert(out, 1, "p1 = p1 + x; p2 = p2 * 0.5 + p1; p3 = p3 - p2; p4 = p4 * 0.25 + p3; p5 = p5 + p4 * 0.125")
    out[#out + 1] = "s = s + p5 * 0.001"
  end
  local lo = pick{"1", "1", "2", "2", "2", "3", "k", "lo"}
  local hi = pick{"n", "n", "n", "n", "n", "n - 1", "k", "lo - 1"}
  return "for i = " .. lo .. ", " .. hi .. pick{"", "", "", "", "", "", ", 1", ", st", ", -1"} .. " do " ..
    table.concat(out, "\n      ") .. "\n      ::cont:: end"
end

print("-- fuzzgen_arr.lua seed " .. seed)
print([[
local sin, max, sqrt = math.sin, math.max, math.sqrt
local late, at, u1, m, o, ks, call = false, 0, nil, nil, {}, "k1", 0
local inco, junk, act = false, {}, 1
local function mk (n, f, odd)
  local t = {}
  for i = -2, n + 1 do t[i] = i * f + 0.25 end
  if odd == 1 then t[n // 2 + 1] = 3 elseif odd == 2 then t[n] = "4"
  elseif odd == 3 then t[n // 2 + 1] = nil elseif odd == 4 then t[n // 2 + 1] = -0.0
  elseif odd == 5 then t[n // 2 + 1] = 0/0
  elseif odd == 6 then setmetatable(t, {__index = function (_, k) return 0.5 end})
  elseif odd == 7 then setmetatable(t, {__newindex = function (t, k, v) rawset(t, k, 0.125) end}) end
  return t
end
-- the old arrays are freed; others take their memory
local function reuse (n)
  if act % 3 == 0 then collectgarbage() end
  for i = 1, 6 do junk[i] = mk(n + i % 3, 1e6 * i) end
end
local function grow (t, n)
  for i = 1, (act % 4 + 1) * (n + 3) do if rawget(t, i) == nil then rawset(t, i, i * 0.25) end end
  reuse(n)
end
local function shrink (t, n)   -- most items gone, a rehash, and back
  local old = {}
  for i = 1, n + 1 do old[i] = rawget(t, i); if i > 3 then rawset(t, i, nil) end end
  for i = 1, 40 do rawset(t, "h" .. i, i) end
  reuse(n)
  if act % 2 == 0 then for i = 1, n + 1 do rawset(t, i, old[i]) end end
end
local function copy (t) local r = {}; for i = -2, 60 do r[i] = rawget(t, i) end return r end
local function get (t, k) return t[k] end
local function put (t, k, v) t[k] = v end
local function add (p, q, i) local v = p[i] + q[i] * 0.5; p[i] = v; return v end
local function rec2 (p, i, x) p[i] = p[i - 1] * 0.5 + x; return p[i] end
local function sel (p, q, i) if i % 2 == 0 then return p end return q end
local function n1 (p, q, i) p, q = q, p; p[i] = q[i]; q = p end
local cur                      -- the tables of the running call
local N = 0
local function change ()
  local t = cur[act % 4 + 1]
  if act % 7 == 0 then grow(t, N) elseif act % 7 == 1 then shrink(t, N)
  elseif act % 7 == 2 then t[at] = 4 elseif act % 7 == 3 then t[at] = 9.5
  elseif act % 7 == 4 then t[at + 1] = nil elseif act % 7 == 5 then t[at + 1] = 8.5; t.zz = 1
  else rawset(t, N + 2, 0.5); reuse(N) end
end
local function swp () cur[1], cur[2] = cur[2], cur[1]; m[1], m[2] = m[2], m[1]; u1 = cur[3] end
local function yield (t) if inco then coroutine.yield(t) end end
local LV
local function names (l)       -- another table, step or index for a local variable
  for q = 1, 40 do
    local nm, v = debug.getlocal(l, q)
    if not nm then break end
    if act % 6 == 0 and nm == "a" then debug.setlocal(l, q, cur[2])
    elseif act % 6 == 1 and nm == "b" then debug.setlocal(l, q, mk(N, 3.5))
    elseif act % 6 == 2 and nm == "(for state)" and math.type(v) == "integer" and v == 1 then debug.setlocal(l, q, 2); break
    elseif act % 6 == 3 and nm == "i" and math.type(v) == "integer" then debug.setlocal(l, q, v + 1); break
    elseif act % 6 == 4 and nm == "s" then debug.setlocal(l, q, 1.5) end
  end
end
local function ev (i) if late then if act % 2 == 0 then change() else names(3) end end end
local function hook (n)
  if not late then return end
  debug.sethook(function () debug.sethook(); if act % 2 == 0 then change() else names(3) end end, act % 3 == 0 and "l" or "", n)
end
local MM = setmetatable({}, {__len = function () if late then change() end return 1 end,
  __index = function (_, k) if late then change() end return 0.5 end,
  __newindex = function () if late then change() end end,
  __add = function (_, s) if late then change() end return s end})]])
local NF = 3
for f = 1, NF do
  local s = {}
  for _ = 1, R(2) do s[#s + 1] = loop() end
  local body = "for r = 1, " .. pick{"2", "3", "k", "4"} .. " do\n    " ..
    maybe(2, pick(T) .. " = m[r % 4 + 1] ") .. maybe(4, pick(T) .. ", " .. pick(T) .. " = m[r % 4 + 1], m[(r + 1) % 4 + 1] ") ..
    table.concat(s, "\n    ") .. "\n  end"
  if R(4) == 1 then body = loop() .. "\n  " .. maybe(2, loop()) end
  print("local function f" .. f .. " (a, b, n, k, lo, st)\n  local s, x, y, c, d = 0.5, 1.5, 2.5, u1, m[4]\n  " ..
        "local p1, p2, p3, p4, p5 = 0.5, 0.25, 1.5, 2.5, 3.5\n  " .. body .. "\n  return s, x, y\nend")
end
print([[
local function show (v)
  return math.type(v) == "float" and (string.pack(">d", v):gsub(".", function (c) return string.format("%02x", c:byte()) end)) or
         type(v) == "table" and "table" or tostring(v) end
local function sum (t)
  if type(t) ~= "table" then return tostring(t) end
  local s = 0
  for i = -2, 70 do
    local v = rawget(t, i)
    local h = v == nil and 7 or math.type(v) == "float" and string.unpack("i8", string.pack("d", v)) or
              math.type(v) == "integer" and v + 12345 or #tostring(v)
    s = s * 1099511628211 ~ h
  end
  return string.format("%x", s)
end
local function run (name, f, seed)
  local r = seed
  local function rnd (n) r = (r * 1103515245 + 12345) % 2147483648; return r // 65536 % n + 1 end
  for c = 1, 130 do
    call = c; late = c > 70 or c % 9 == 0
    local n = late and 4 + rnd(24) or 14
    N, at, act = n, 1 + rnd(n), late and rnd(420) or 6
    local function odd () return late and rnd(4) == 1 and rnd(9) or 0 end
    m = {mk(n, 0.5, odd()), mk(n, -0.75, odd()), mk(n, 1.25, odd()), mk(late and rnd(3) == 1 and n - 2 or n, 0.1, odd())}
    if late and rnd(4) == 1 then m[2] = m[1] end
    if late and rnd(5) == 1 then m[3] = m[rnd(4)] end
    u1 = m[3]
    cur = {m[1], m[2], m[3], m[4]}
    local all = {m[1], m[2], m[3], m[4]}
    local k, lo, st = rnd(3), rnd(4), late and rnd(3) or 1
    local out = {name, c}
    local function go () return f(all[1], all[2], n, k, lo, st) end
    local res
    if rnd(3) == 1 then
      inco = true
      local co = coroutine.create(go)
      local z = 0
      repeat
        res = {coroutine.resume(co)}
        z = z + 1
        if coroutine.status(co) == "suspended" then
          if late then change() end
          if act % 5 == 0 and late then debug.setlocal(co, 1, 1, all[2]) end
        end
      until coroutine.status(co) == "dead" or z > 60
      inco = false
    else res = {pcall(go)} end
    debug.sethook()
    for i = 1, 4 do out[#out + 1] = show(res[i]) end
    for i = 1, 4 do out[#out + 1] = sum(all[i]); out[#out + 1] = sum(m[i]) end
    out[#out + 1] = sum(u1)
    print((table.concat(out, " "):gsub("0x%x+", "PTR")))
  end
end]])
for f = 1, NF do print(string.format("run('f%d', f%d, %d)", f, f, R(1 << 20))) end
