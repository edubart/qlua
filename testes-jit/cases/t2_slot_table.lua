-- items of a table that comes from a call, so that it stays in its slot: late it is no table, another
-- one without the item, with the item in its hash part, or with a metatable
local mt = {__index = function(t, k) return 7 end, __newindex = function(t, k, v) rawset(t, k, v) rawset(t, "set", k) end}
local late = {
  str = function() return "abc" end, null = function() return nil end, empty = function() return {} end,
  hash = function(v) return {[0] = v, [300] = v, [2] = v, [5] = v} end,
  other = function() return {"a", "b", "c", "d", "e"} end, meta = function(v) return setmetatable({v}, mt) end,
}
local names = {"str", "null", "empty", "hash", "other", "meta"}
local vals = {"1.5", "7", "{3}", "true", "'s'"}
-- (f: a float, z: 0, which is in the hash part; 300 is no operand of an instruction)
local bodies = {
  "r = t[j]", "r = t[2]", "r = t[f]", "r = t[300]", "r = t[z]", "r = t[z] + 0.5", "r = t[f] + 0.5", "r = t[f] + 1", "r = t[f][1]", "r = t[z][1]",
  "t[j] = V", "t[2] = V", "t[f] = V", "t[300] = V", "t[z] = V", "t[f] = t[f] + 1", "t[f] = t[f] * 0.5", "t[z] = t[z] + 1", "t[z] = t[z] * 0.5",
  "if t[2] then q = q + 1 end", "if t[z] then q = q + 1 end", "if t[300] then q = q + 1 end", "r = t[2] == true",
  "t[f] = x; x = x + 1", "t[z] = x; x = x + 1", "t[f] = y; y = y * 0.5", "t[z] = y; y = y * 0.5", "t[300] = x; x = x + 1", "t[300] = y; y = y * 0.5",
}
local function show(v)
  if type(v) ~= "table" then return (tostring(v):gsub("^[^:]*:%d+: ", "")) end
  local r = {}
  for _, k in ipairs { 0, 1, 2, 3, 5, 6, 300, "set" } do local x = rawget(v, k); r[#r + 1] = type(x) == "table" and "T" or tostring(x) end
  return "{" .. table.concat(r, " ") .. "}"
end
for nr2 = 2, 2 * #bodies + 1 do
  local nr, body = nr2, bodies[nr2 // 2]
  for _, val in ipairs(body:find "V" and vals or body:find "%]%[" and {"{3}"} or body:find "%+" and {"1.5", "7"} or body:find "^r" and vals or {vals[1], vals[2]}) do
    local src = ([[local late, T = ...
      return function(n, from, z)
        local r, q, x, y = 0, 0, 1, 1.0
        for i = 1, n do local j = i % 5 + 1; local f = j + 0.0; local t = GET; BODY if i == from then q = r end end
        return q, x, y end]]):gsub("BODY", (body:gsub("V", val))):gsub("GET", nr % 2 == 0 and "T[i == from and 2 or 1]" or "rawget(T, i == from and 2 or 1)")
    local out = {}
    for _, ev in ipairs(names) do
      local v = load("return " .. val)()
      local a = {[0] = v, v, v, v, v, v, v, [300] = v}
      local T = {a, late[ev](v)}
      local f = load(src)(late, T)
      f(30, 0, 0); f(30, 0, 0)
      local ok, r, x, y = pcall(f, 30, 20, 0)
      out[#out + 1] = ev .. ": " .. tostring(ok) .. " " .. show(r) .. " " .. tostring(x) .. " " .. tostring(y) .. " " .. show(T[2]) .. show(a)
    end
    print(body, val, table.concat(out, "; "))
  end
end
