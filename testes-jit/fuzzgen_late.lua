-- random programs with objects that get keys after their constructor: the fields must be
-- those of tables made by 'rawset'.  lua fuzzgen_late.lua SEED [order]: their order, too
-- (it differs in 2% of the programs already with tier 1's templates, which have the keys
-- in the order of the first tables)
math.randomseed(tonumber(arg[1]) or 1)
local R = math.random
local K = {"a", "b", "c", "d", "ee", "ff", "gg", "hh", "__index", "__len", "k9", "zz"}
local function key() return K[R(#K)] end
local function value(k)
  if k == "__index" then return "P" elseif k == "__len" then return "three" end
  return ({"i", "i + 0.5", "'s' .. i", "P", "i * 3", "true", "7"})[R(7)]
end
local function body(depth, n)  -- two texts: with fields and with 'rawset'
  local a, b = {}, {}
  for _ = 1, n do
    local k, r = key(), R(10)
    local x, y
    if r <= 6 then
      local v = value(k)
      x = ("o.%s = %s"):format(k, v); y = ("rawset(o, %q, %s)"):format(k, v)
    elseif r == 7 then
      x = ("o.%s = nil"):format(k); y = ("rawset(o, %q, nil)"):format(k)
    elseif r == 8 then
      x = ("if o.%s then s = s + 1 end"):format(k); y = x
    elseif depth < 2 then
      local c = ("if i %% %d == %d then"):format(R(2, 5), R(0, 1))
      local x1, y1 = body(depth + 1, R(3))
      local x2, y2 = body(depth + 1, R(0, 2))
      x = c .. " " .. x1 .. " else " .. x2 .. " end"; y = c .. " " .. y1 .. " else " .. y2 .. " end"
    else x = "s = s + i"; y = x end
    a[#a + 1] = x; b[#b + 1] = y
  end
  return table.concat(a, " "), table.concat(b, " ")
end
print("local sort = " .. (arg[2] and "function() end" or "table.sort"))
print[[
local P, G = {zz = 1}, {}
local function three() return 3 end
local function show(t)
  local s = {}
  for k, v in next, t do s[#s + 1] = k .. "=" .. (type(v) == "table" and "T" or type(v) == "function" and "F" or tostring(v)) end
  sort(s)
  return table.concat(s, " ")
end]]
for f = 1, 4 do
  local c, seen = {}, {}
  for _ = 1, R(0, 4) do
    local k = key()
    if not seen[k] and k:sub(1, 1) ~= "_" then seen[k] = true; c[#c + 1] = k .. " = " .. value(k) end
  end
  c = "local o = {" .. table.concat(c, ", ") .. "}"
  local x, y = body(0, R(2, 6))
  local keep = R(3) == 1 and "G[i % 3 + 1] = o" or R(2) == 1 and "if i % 7 == 0 then G[1] = o end" or
               "if i == n then G[2] = setmetatable({}, o); s = s + #G[2] G[1] = o end"
  for j, t in ipairs{x, y} do
    print(("local function f%d%s(n) local s = 0 for i = 1, n do %s %s %s end return s end")
          :format(f, j == 1 and "" or "r", c, t, keep))
  end
end
print("for r = 1, " .. R(4, 12) .. " do")
for f = 1, 4 do
  print(([[
  G = {}; local s, g = f%d(r * 5), G; G = {}; local t = f%dr(r * 5)
  print(%d, r, s, s == t)
  for i = 1, 3 do
    if g[i] and show(g[i]) ~= show(G[i]) then print("fields", i, show(g[i]), show(G[i])) end
    if g[i] and getmetatable(g[i]) then
      local m, q = getmetatable(g[i]), getmetatable(G[i])
      if show(m) ~= show(q) or g[i].zz ~= G[i].zz then print("meta", show(m), show(q), g[i].zz, G[i].zz) end
    end
  end]]):format(f, f, f))
end
print("end")
