-- Random loops over objects with tables in fields and items, which are used
-- several times in a turn (o.pos.x = o.pos.x + ..; t[i].x = t[i].x + ..),
-- while stores change which table is there: by the same or another object, by
-- an inlined function, by C, after an 'if'.
-- lua fuzzgen_subobj.lua SEED > prog.lua
local seed = math.tointeger(arg[1]) or 1
local _, R = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local out = {}
local function p (...) out[#out + 1] = string.format(...) end
local function pick (...) return (select(R(select('#', ...)), ...)) end

local N = pick(5, 12, 30)
p("local N = %d", N)
p("local M = {} M.__index = M")
p("local T, U = {}, {}")
p("local function sub (i) return {x = i + 0.5, y = i * 0.25, n = i} end")
p("local function new (i)")
p("  local o = {%s}", pick("pos = sub(i), vel = sub(-i), id = i",
  "id = i, vel = sub(-i), pos = sub(i)",
  "pos = sub(i), vel = sub(-i), id = i, extra = 1, more = 2"))
p("  return %s", pick("o", "setmetatable(o, M)", "setmetatable(o, M)"))
p("end")
p("local shared = sub(1)")
p("for i = 1, N do T[i] = new(i); U[i] = sub(i) end")
p("for i = 1, N, %d do T[i].pos = shared end", R(2, 5))
p("function M:move (d) self.pos.x = self.pos.x + self.vel.x * d "
  .. "self.pos.y = self.pos.y + self.vel.y * d end")
p("function M:swap () self.pos, self.vel = self.vel, self.pos end")
p("function M:turn (v) self.vel = v end")
p("function M:sum () return self.pos.x + self.pos.y - self.vel.x end")
p("setmetatable(T, nil)")

local function obj () return pick("o", "o", "o", "q", "T[i]", "T[k]") end
local function tab ()
  return pick("%s.pos", "%s.pos", "%s.vel"):format(obj())
end
local function any () return pick(tab, tab, function ()
  return pick("U[i]", "U[i]", "U[k]") end)() end
local function num ()
  return pick("0.5", "i", "c") == "c" and "0.125"
    or any() .. pick(".x", ".y", ".n")
end
local function stmt (depth)
  local r = R(14)
  if r <= 5 then
    local a, f = any(), pick(".x", ".y", ".n")
    return ("%s%s = %s%s %s %s * 0.25"):format(a, f, a, f, pick("+", "-"),
                                              num())
  elseif r <= 7 then return "s = s * 0.5 + " .. num() .. " - " .. num()
  elseif r == 8 then return tab() .. " = " .. any()
  elseif r == 9 then return pick("U[i]", "U[k]") .. " = " .. any()
  elseif r == 10 then
    return pick("o = q", "o = T[k]", "k = i", "k = k % N + 1", "q = o",
                "setq()", "setq()")
  elseif r == 11 then
    return pick("M.move(o, 0.25)", "M.swap(o)", "M.turn(o, U[i])",
                "s = s + M.sum(o)", "M.move(q, 0.5)", "M.swap(q)")
  elseif r == 12 then
    return pick("rawset(o, 'pos', U[k])", "rawset(U, i, o.vel)",
                "table.insert(L, o.pos)", "s = s + math.max(o.pos.x, 1)")
  elseif depth > 0 then
    return ("if %s then %s %s end"):format(
      pick("i % 3 == 0", "s > 10", "o.pos == q.pos", "r == 40", "o.id > 3"),
      stmt(depth - 1), R(2) == 1 and "else " .. stmt(depth - 1) or "")
  else return "s = s + o.id" end
end

for f = 1, R(2, 3) do
  p("local function f%d (r)", f)
  p("  local s, k, L = 0.0, %d, {}", R(N))
  p("  local q = T[k]")
  if R(3) == 1 then p("  local function setq () q = T[k] end")
  else p("  local function setq () end") end
  p("  for i = 1, N do")
  p("    local o = T[i]")
  for _ = 1, R(2, 7) do p("    %s", stmt(1)) end
  p("  end")
  p("  return s")
  p("end")
end
p("local e = 0")
p("local function clean (x) return x == x and math.abs(x) < 1e9 and x or 1 end")
p("for r = 1, %d do", pick(30, 80))
for f = 1, 3 do
  p("  if f%d then local s = clean(f%d(r)) e = (e * 0.5 + s) end", f, f)
end
p("  for i = 1, N do")
p("    for _, t in ipairs{T[i].pos, T[i].vel, U[i]} do")
p("      t.x, t.y, t.n = clean(t.x), clean(t.y), clean(t.n)")
p("    end")
p("  end")
if R(2) == 1 then
  p("  if r == %d then T[%d] = new(3) end", R(10, 30), R(N))
end
p("  if r %% 10 == 0 then print(r, string.format('%%.14g', e)) end")
p("end")
p("for i = 1, N do print(string.format('%%.14g %%.14g %%.14g %%s', T[i].pos.x, "
  .. "T[i].vel.y, U[i].n, tostring(T[i].pos == shared))) end")
local text = table.concat(out, "\n")
for f = 1, 3 do  -- (the functions that there are)
  if not text:find("function f" .. f, 1, true) then
    text = text:gsub("  if f" .. f .. " then [^\n]*\n", "")
  end
end
print(text)
