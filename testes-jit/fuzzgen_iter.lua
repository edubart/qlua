-- testes-jit/fuzzgen_iter.lua SEED: random 'for ... in' loops over iterators
-- written in Lua: closures with state, functions of state and control,
-- several results, other functions at the same place, errors and yields.
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function w (...) out[#out + 1] = table.concat({ ... }) .. "\n" end
w [[
local up, co = 1, false
local function cut (x)
  if type(x) ~= "number" then return 3 end
  if x ~= x or x > 1e6 or x < -1e6 then return 1 end
  return x
end
local O = {}
for i = 1, 12 do O[i] = { v = i, w = i / 2, n = false } end
for i = 1, 11 do O[i].n = O[i + 1] end
O[12].n = nil
local lists = { { 1, 2, 3, 4 }, { 4.5, 2, 1 }, {}, { 7, 8, 9, 10.5, 11, 12 },
  { 1, false, 2 }, O, { "4", 2 } }]]
local function rest (v)  -- the further results
  return pick { v, v, v .. ", " .. v .. " * 2", v .. ", c, up", v .. ", nil, 1",
                v .. ", " .. pick { "c", "n", "'s'", "0.5" } }
end
local function extra ()
  local k = R(14)
  if k == 1 then return "if co and c % 5 == 0 then coroutine.yield(c) end; " end
  if k == 2 then return "if c == " .. R(5, 60) .. " then error('e' .. c) end; " end
  if k <= 5 then return "up = cut(up + c); " end
  if k == 6 then return "n = cut(n) + 0; " end
  return ""
end
-- makers: give an iterator, a state and a first control value
local NI = R(3, 6)
for h = 1, NI do
  local k = R(7)
  local stop = pick { "return", "return nil", "return nil, 5" }
  w("local function it", h, " (t, n)")
  if k == 1 then
    w("  local c = 0; return function () c = c + 1; ", extra(),
      "local v = t[c]; if v ~= nil then return ", rest("v"), " end ",
      pick { "", stop }, " end")
  elseif k == 2 then
    w("  return function (s, c) c = c + ", pick { "1", "1", "0.5", "2" }, "; ", extra(),
      "if c > s then ", stop, " end return ", rest("c"), " end, n, 0")
  elseif k == 3 then
    w("  local c = n; return function () ", extra(),
      "if c <= 0 then ", stop, " end c = c - 1; return ", rest("c"), " end")
  elseif k == 4 then
    w("  return function (s, o) local c = 1; if o then o = o.n else o = s end; ", extra(),
      "if o then return ", pick { "o", "o, o.v", "o, o.w, o.v" }, " end end, O[1 + n % 12]")
  elseif k == 5 then
    w("  local f, s, c0 = it", R(1, h > 1 and h - 1 or 1), "(t, n)")
    if h == 1 then out[#out] = "  local f, s, c0 = next, t\n" end
    w("  return function (s, c) local a, b = f(s, c); if a == up then return a, 1 end return a, b end, s, c0")
  elseif k == 6 then
    w("  return function (s, c) c = c + 1; local v = s[c]; ", extra(),
      "if v ~= nil then return c, ", rest("v"), " end end, t, 0")
  else
    w("  local x, y = 0, 1; return function () x = x + 1; if x > 3 then x = 1; y = y + 1; if y > n % 4 + 1 then ",
      stop, " end end; local c = x; ", extra(), "return x, y, x * y + up end")
  end
  w("end")
end
w("local function call (n) return setmetatable({}, { __call = function (_, s, c) c = (c or 0) + 1; if c < n then return c, s end end }), n end")

local function num (d, vars)
  local k = R(7)
  if d > 1 or k <= 3 then return "cut(" .. pick(vars) .. ")" end
  if k == 4 then return pick { "1", "2", "0.5", "up" } end
  return "(" .. num(d + 1, vars) .. pick { " + ", " - ", " * " } .. num(d + 1, vars) .. ")"
end
local n = 0
local function loop (vars, d, ind)
  n = n + 1
  local names = {}
  for k = 1, R(1, 4) do names[k] = "v" .. n .. k end
  local inner = table.move(vars, 1, #vars, 1, {})
  for _, v in ipairs(names) do inner[#inner + 1] = v end
  w(ind, "for ", table.concat(names, ", "), " in ",
    R(12) == 1 and "(i % 40 == 39 and call or it" .. R(NI) .. ")" or
    R(8) == 1 and "(i % " .. R(2, 30) .. " == 1 and it" .. R(NI) .. " or it" .. R(NI) .. ")" or
    "it" .. R(NI), "(t, m) do")
  for _ = 1, R(1, 3) do
    local k = R(10)
    if k <= 5 then w(ind, "  ", pick { "a", "b", "c" }, " = cut(", num(0, inner), ")")
    elseif k == 6 and d < 2 then loop(inner, d + 1, ind .. "  ")
    elseif k == 7 then w(ind, "  if ", num(1, inner), " > ", R(3, 90), " then break end")
    elseif k == 8 then w(ind, "  if a == ", R(9), " then goto e", n, " end")
    elseif k == 9 then w(ind, "  if ", names[1], " == 3 then fs[#fs + 1] = function () return ",
                         names[1], ", ", names[#names], " end end")
    else w(ind, "  if i % 31 == 30 then print(", table.concat(names, ", "):gsub("v%w+", "show(%0)"), ") end") end
  end
  out[#out + 1] = ind .. "  ::e" .. n .. "::\n"
  w(ind, "end")
end
w("local function show (x) return type(x) == 'table' and 't' or x end")
w("local function body (N)")
w("  local a, b, c, fs = 1, 2, 0.5, {}")
w("  for i = 1, N do")
w("    local t, m = lists[i % ", R(2, 7), " + 1], i % 9")
for _ = 1, R(1, 3) do loop({ "a", "b", "c", "i" }, 0, "    ") end
w("    if i % 25 == 0 then print(i, a, b, c, up) end")
w("    if #fs > 9 then print(#fs, show(fs[9]())); fs = {} end")
w("  end")
w("  return a, b, c")
w("end")
w [[
for r = 1, 3 do
  up, co = r, false
  print(pcall(body, 60 + r * 30))
  co = true
  local f = coroutine.wrap(function () return "end", pcall(body, 100) end)
  for _ = 1, 400 do
    local t = table.pack(f())
    if _ % 50 == 0 or t[1] == "end" then print(table.unpack(t, 1, t.n)) end
    if t[1] == "end" then break end
  end
end]]
io.write((table.concat(out):gsub("goto (e%d+) end\n", "goto %1 end\n")))
