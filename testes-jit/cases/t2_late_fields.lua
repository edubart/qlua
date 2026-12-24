-- fields of tables that come out of a list; late one of them has another layout, or the field is gone
local layouts = {
  same = function() return {x = 3, y = 4.5, z = "z", w = {1}} end,
  float = function() return {x = 3.5, y = 4, z = "z", w = {1}} end,
  str = function() return {x = "3", y = "4.5", z = 1, w = 2} end,
  size = function() return {x = 3, y = 4.5, z = "z", w = {1}, v = 1, u = 2, t = 3, s = 4, r = 5} end,
  one = function() return {x = 3} end,
  other = function() return {a = 1, b = 2, c = 3, d = 4} end,
  ints = function() return {[10] = 1, [20] = 2, [30] = 3, [40] = 4} end,
  empty = function() return {} end,
  gone = function() local t = {x = 3, y = 4.5, z = "z", w = {1}} t.x = nil t.y = nil return t end,
  dead = function() local t = {x = 3, y = 4.5, z = "z", w = {1}} t.x = nil t.y = nil collectgarbage() return t end,
  meta = function() return setmetatable({}, {__index = {x = 5, y = 6}, __newindex = function(t, k, v) rawset(t, k, {"set"}) end}) end,
  nomm = function() return setmetatable({}, {}) end,
  notable = function() return 7 end,
}
local names = {"same", "float", "str", "size", "one", "other", "ints", "empty", "gone", "dead", "meta", "nomm", "notable"}
local bodies = {
  "s = s + t.x", "s = s + t.x + 0.5", "s = s + t.y * 0.5", "t.x = i", "t.x = i + 0.5", "t.x = p; p = p + 1", "t.x = q; q = q * 0.5",
  "t.x = t.x + 1", "t.x = t.x * 0.5", "t.x = t.x + t.y", "t.x = 'k'", "t.x = v", "t.x = v; t.y = v", "t.x = 'k'; t.y = 'l'", "r = t.x; t.x = 'k'",
  "r = t.w[1]", "r = t.w", "t.w[1] = i", "t.x = nil", "t.x = 1; t.y = 2", "local _ENV = t; x = v; r = y", "local _ENV = t; x = 'k'",
  "local k = t.z; r = k == 'z'", "r = t.x and t.y", "if t.x == 3 then r = i end", "if t.x < 9 then r = i end",
}
local pr = {}
local function show(v)
  if type(v) ~= "table" then return (tostring(v):gsub("^[^:]*:%d+: ", "")) end
  local r = {}
  for _, k in ipairs { "x", "y", "z", "w", 1 } do
    local x = rawget(v, k)
    r[#r + 1] = type(x) == "table" and "T" .. (type(x[1]) == "table" and "T" or tostring(x[1])) or tostring(x)
  end
  return "{" .. table.concat(r, " ") .. "}"
end
-- first: what the loop sees while it is compiled: one layout, two, or tables of mixed types
for _, first in ipairs { {"same", "same"}, {"same", "size"}, {"same", "float"}, {"size", "float"} } do
  for _, body in ipairs(bodies) do
    local out = {}
    for _, ev in ipairs(names) do
      local T = {}
      for i = 1, 30 do T[i] = layouts[first[i % 2 + 1]]() end
      local f = load(([[local T, v, get = ...
        return function(n)
          local s, r, p, q = 0, 0, 1, 1.0
          for i = 1, n do local t = get; BODY end
          return s, r, p, q end]]):gsub("get;", _ % 2 == 0 and "T[i];" or "rawget(T, i);"):gsub("BODY", body))(T, {1})
      f(30); f(30); f(30)
      local a = layouts[ev](); T[11] = a; T[19] = layouts[ev]()
      local ok, s, r, x, y = pcall(f, 30)
      out[#out + 1] = ev .. ":" .. show(s) .. "," .. show(r) .. "," .. tostring(x) .. "," .. tostring(y) .. "," .. show(a)
    end
    print(first[1], first[2], body, table.concat(out, "; "))
  end
end
