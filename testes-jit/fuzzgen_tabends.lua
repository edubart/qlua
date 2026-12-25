-- random programs with table.insert(t, v), table.remove(t), '#t' and stores
-- of nil in lists, also with holes, metatables and records
local _, R = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local function pick (...) return (select(R(select("#", ...)), ...)) end
local out, nl = {}, R(2, 4)
local function w (s) out[#out + 1] = s end
w "local tinsert, tremove = table.insert, table.remove"
w "local function sh(v) return type(v) == 'table' and 'T' .. tostring(rawget(v, 1)) or tostring(v) end"
w "local function dump(t) local r = {} for i = 0, 40 do local v = rawget(t, i) if v ~= nil then r[#r + 1] = i .. '=' .. sh(v) end end return table.concat(r, ' ') end"
w "local function pop(t) return tremove(t) end"
w "local function pop1(t) return table.remove(t) end"
w "local function id(...) return ... end  local function pop2(t) return id(table.remove(t)) end"
for l = 1, nl do
  w(("local t%d = {%s}"):format(l, pick("", "1, 2, 3", "1, nil, 3, nil", "1, 2, 3, 4, [100] = 1", "[100] = 1, [99] = 2", "{1}, {2}", "1.5, 2.5")))
  if R(8) == 1 then w(("setmetatable(t%d, {__newindex = function(t, k, v) rawset(t, k, v) end})"):format(l))
  elseif R(8) == 1 then w(("setmetatable(t%d, {__len = function(t) return 3 end})"):format(l)) end
end
local function T () return "t" .. R(nl) end
local function val ()
  return pick("i", "i * 0.5", "x", "'s' .. i % 7", "{i}", "s", "nil", "false", "#" .. T(), "v")
end
w "local function run(n)"
w "  local s, x, v = 0, 0.5, 1"
w "  for i = 1, n do"
for _ = 1, R(4, 12) do
  local t, o = T(), R(14)
  if R(3) == 1 then w(("    if %s then"):format(pick("i % 3 == 0", "i % 2 == 0", "#" .. t .. " > " .. R(0, 12), "x < 20", "i > n // 2")))
  else w "    do" end
  if o <= 5 then w(("      %s(%s, %s)"):format(pick("tinsert", "table.insert"), t, val()))
  elseif o <= 8 then w(("      v = %s(%s)"):format(pick("tremove", "table.remove", "pop", "pop1", "pop2"), t))
  elseif o == 9 then w(("      tremove(%s)"):format(t))
  elseif o == 10 then w(("      %s[%s] = %s"):format(t, pick("#" .. t, "i % 9", "#" .. t .. " + 1", "R"), pick("nil", val())):gsub("%[R%]", "[1]"))
  elseif o == 11 then w(("      s = s + #%s"):format(t))
  elseif o == 12 then w("      x = x * 0.75 + i")
  elseif o == 13 then w(("      while #%s > %d and s < 1e6 do s = s + 1 if tremove(%s) == nil then break end end"):format(t, R(0, 6), t))
  else w(("      %s[200] = i"):format(t)) end
  w "    end"
end
w "    if #t1 > 30 then t1 = {} end"
w "  end"
w "  return s, x, sh(v) end"
w(("for r = 1, 6 do print(run(%d)) %s end"):format(R(20, 120), R(3) == 1 and "collectgarbage('step')" or ""))
for l = 1, nl do w(("print(#t%d, dump(t%d))"):format(l, l)) end
print(table.concat(out, "\n"))
