-- programs that write fields: new ones, of tables of several shapes, through several names.  lua gset.lua SEED
math.randomseed(tonumber(arg[1])); local R = math.random
local function pick(t) return t[R(#t)] end
local out, ind, depth = {}, 2, 0
local function p(s) out[#out + 1] = ("  "):rep(ind) .. s end
local F = {"a", "b", "c", "d", "e", "x1", "x2", "x3", "x4"}
local O = {"o", "q", "objs[i % 6 + 1]", "objs[i % 2 + 1]", "o.link", "w", "G", "last"}
local function f() return pick(F) end
local function val()
  return pick{"i", "i", "i * 0.5", "nil", "'s'", "true", "s", "{a = i}", "{b = i, c = 2}", "n", "(o.a)", "(q.b)", "(" .. pick(O) .. " or o)." .. f(), "o", "i % 3 == 0 and i or nil"}
end
local stat
local function block(n) ind = ind + 1; depth = depth + 1; for _ = 1, n do stat() end; ind = ind - 1; depth = depth - 1 end
function stat()
  local k, o, g = R(20), pick(O), f()
  if o == "last" or o == "o.link" then o = "(" .. o .. " or o)"  end
  local sep = o:sub(1, 1) == "(" and ";" or ""
  if k <= 8 then p(sep .. o .. "." .. g .. " = " .. val())
  elseif k <= 11 then p(("add(%s.%s)"):format(o, g))
  elseif k == 12 then p(("local v = %s.%s; %s%s.%s = %s; add(%s.%s); add(v)"):format(o, g, "o", "", g, val(), o, g))
  elseif k == 13 then p(pick{"o = objs[i % 6 + 1]", "q = o", "q = objs[i % 3 + 1]", "o = {a = i}", "o = {b = i, d = 1}", "last = o", "o.link = q", "q = {}", "o = setmetatable({a = i}, C)", "o = setmetatable({c = i}, D)"})
  elseif k == 14 and depth < 3 then p(("if i %% %d == %d then"):format(R(2, 9), R(0, 1))); block(R(2)); if R(2) == 1 then p("else"); block(R(2)) end p("end")
  elseif k == 15 and depth < 3 then p(("if %s.%s then"):format(o, g)); block(R(2)); p("end")
  elseif k == 16 and depth < 2 then p(("for j = 1, %d do"):format(R(4))); block(R(3)); p("end")
  elseif k == 17 then p(("rawset(%s, '%s', %s)"):format(o, g, val()))
  elseif k == 18 then p(("set%d(%s, %s)"):format(R(2), o, val()))
  elseif k == 19 then p(("objs[i %% 6 + 1] = %s"):format(pick{"{}", "{a = 1, b = 2}", "{e = i}", "setmetatable({}, C)", "setmetatable({d = i}, D)"}))
  else p(("C.%s = %s"):format(pick{"x1", "x4", "d"}, val())) end
end
out[1] = [[
local h, s, news = 0, 0, 0
local C = {b = 10, x2 = "cx2"}; C.__index = C
local D = {__newindex = function(t, k, v) news = news + 1; rawset(t, k, v) end}
G = {a = 1}
local function add(v)
  local t = math.type(v) or type(v)
  if t == "integer" then h = h * 7 + v elseif t == "float" then h = h * 7 + (v * 4 // 1 | 0) + 1
  elseif t == "nil" then h = h * 3 + 1 elseif t == "string" then h = h * 5 + #v
  elseif t == "boolean" then h = h * 5 + (v and 3 or 4) else h = h * 11 + (rawget(v, "a") and 5 or 6) end
  h = h & 0xffffffffff; s = h % 1000
end
local function set1(o, v) o.x1 = v end
local function set2(o, v) o.d = v; o.a = o.a or 1 end
local names = {"a", "b", "c", "d", "e", "x1", "x2", "x3", "x4"}
local function run(n)
  local objs = {{}, {a = 1}, {a = 2, b = 3}, {c = 1}, setmetatable({}, C), setmetatable({b = 1}, D)}
  local o, q, w, last = objs[1], objs[2], {}, nil
  for i = 1, n do]]
for _ = 1, R(3, 11) do stat() end
out[#out + 1] = [[
  end
  for j = 1, 6 do for _, k in ipairs(names) do add(rawget(objs[j], k)) end end
  for _, k in ipairs(names) do add(o[k]); add(q[k]); add(w[k]); add(G[k]); add(C[k]) end
  local c = 0 for k in pairs(w) do c = c + 1 end
  print(n, h, news, c)
end
for k = 1, 5 do print(pcall(run, 40 * k)) end
collectgarbage() for k = 1, 4 do print(pcall(run, 250)) end]]
print(table.concat(out, "\n"))
