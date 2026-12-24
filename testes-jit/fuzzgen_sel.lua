-- random programs with select(...) of '...'
local seed = tonumber(arg[1]); math.randomseed(seed)
local r = math.random
local function pick (t) return t[r(#t)] end
local out = {}
local function P (...) out[#out + 1] = string.format(...) end
P("local N, F, OBJ = nil, function (x) return x end, setmetatable({}, {__index = function (t, k) return k end})")
for f = 1, 3 do
  local np = r(0, 2)
  P("local function f%d (n%s, ...)", f, np > 0 and (np > 1 and ", p, q" or ", p") or "")
  P("  local s, k, c, u = 0.0, 1.5, 0, 0")
  P("  for i = 1, n do")
  if r(2) == 1 then P("    k = k * 0.99 + i * 0.5") end
  for _ = 1, r(1, 4) do
    local ix = pick{"i % 3 + 1", "i", "1", "2", "-1", "-2", "'#'", "'#'", "i % 5 + 1", "-(i % 3) - 1", "c % 4 + 1", "2.0", "'2'"}
    local a = ("select(%s, ...)"):format(ix)
    local k = r(8)
    if k == 1 then P("    s = s + (%s or 7)", a)
    elseif k == 2 then P("    local v = %s; if v then c = c + 1 else u = u + 1 end", a)
    elseif k == 3 then P("    local v = %s; s = s + (type(v) == 'number' and v or 3)", a)
    elseif k == 4 then P("    local v, w = %s; if w then u = u + 1 end; if v == 2 then c = c + 1 end", a)
    elseif k == 5 then P("    c = c + select('#', %s)", a)
    elseif k == 6 then P("    local x = {%s}; c = c + #x", a)
    elseif k == 7 then P("    s = s + (tonumber((%s)) or 1)", a)
    else P("    s = s * 0.5 + ((%s) or i)", a) end
  end
  if r(3) == 1 then P("    if i %% 50 == 49 then c = c + F(i) end") end
  if r(4) == 1 then P("    if i > 90 then break end") end
  P("  end") P("  return s, c, u") P("end")
end
local vals = {"1", "2.5", "3", "nil", "true", "'4'", "'x'", "-7", "1e10", "0", "false"}
for c = 1, 24 do
  local a = {}
  for i = 1, r(4) == 1 and 0 or r(0, 6) do a[i] = pick(vals) end
  local s = table.concat(a, ", ")
  if r(12) == 1 then P("local os = select; select = %s", pick{"function (n, ...) return 5, 6 end", "OBJ", "os", "type", "math.max"}) end
  local f = r(3)
  P("for j = 1, %d do local ok, a, b, c = pcall(f%d, %d%s); if j %% %d == 0 or not ok then print(%d, ok, a, b, c) end if not ok then break end end",
    pick{2, 5, 40}, f, pick{5, 60, 120}, s ~= "" and ", " .. s or "", pick{2,5}, c)
  if r(4) == 1 then P("(function (a) return (function (b) return a + b end)(1) end)(2)") end
end
io.write(table.concat(out, "\n"), "\n")
