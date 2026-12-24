-- items stored and read by index, with a constant key and a changing one; late the table has a hole with '__newindex', no such item, or others
local function mt(t, nx) return setmetatable(t, nx and {__newindex = function(t, k, v) rawset(t, k, v == 7 and "seven" or {v}) end, __index = function(t, k) return k * 10 end} or {}) end
local function hole(t) t[1], t[2], t[3] = nil return t end
local layouts = {
  same = function() return {1, 2, 3, 4} end,
  floats = function() return {1.5, 2.5, 3.5, 4.5} end,
  hole = function() return hole {1, 2, 3, 4} end,
  plainmt = function() return mt(hole {1, 2, 3, 4}) end,
  new = function() return mt(hole {1, 2, 3, 4}, true) end,
  fullnew = function() return mt({1, 2, 3, 4}, true) end,
  empty = function() return {} end,
  emptynew = function() return mt({}, true) end,
  hash = function() return {[3] = 3, [2] = 2, [1] = 1, x = 1} end,
  str = function() return {"1", "2", "3", 4} end,
  bool = function() return {false, true, false} end,
}
local names = {"same", "floats", "hole", "plainmt", "new", "fullnew", "empty", "emptynew", "hash", "str", "bool"}
local bodies = {
  "t[KEY] = i", "t[KEY] = i + 0.5", "t[KEY] = 7", "t[KEY] = 'k'", "t[KEY] = v", "t[KEY] = t[4]", "t[KEY] = i; t[KEY] = i + 1", "s = s + t[4]; t[KEY] = i",
  "s = s + t[4]; t[KEY] = i * 0.5", "s = s + t[4]; t[KEY] = 7", "s = s + t[4]; t[KEY] = v", "p = p + 1; t[KEY] = p", "q = q * 0.5; t[KEY] = q",
  "s = s + t[KEY]", "s = s + t[KEY] * 0.5", "local x = t[KEY]; if x == nil then s = s + 1 else s = s + x end", "t[KEY] = t[KEY] + 1", "t[KEY] = -t[KEY]",
}
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local function show(v) return type(v) == "table" and "T" .. show(v[1]) or type(v) == "string" and (v:gsub("^[^:]*:%d+: attempt to ", "")) or tostring(v) end
for b, body in ipairs(bodies) do
  for _, key in ipairs {"2", "k", "i % 3 + 1"} do
    for mixed = 0, 2 do  -- arrays of integers, of integers and floats by turns, or with a metatable
      local out = {}
      local f = load("local T, v, k = ...; return function(n) local s, p, q = 0, 0, 1.0; for i = 1, n do local t = T[i]; " .. body:gsub("KEY", function() return key end) .. " end return s, p, q end", "=f")
      for _, name in ipairs(names) do
        local T = {}
        for i = 1, 40 do
          T[i] = {i, i + 1, i + 2, i + 3}
          if mixed == 1 and i % 2 == 0 then T[i] = {i / 4, i / 2, i + 0.5, i * 1.5} end
          if mixed == 2 then mt(T[i], true) end
        end
        local g = f(T, "v", 2)
        g(40); g(40); g(40)
        T[23] = layouts[name](); T[30] = layouts[name]()
        deep(12); local ok, s = pcall(g, 40); deep(12); local _, r = pcall(g, 40)
        local t = T[23]
        out[#out + 1] = show(s) .. "/" .. show(r) .. "/" .. show(rawget(t, 1)) .. "/" .. show(rawget(t, 2)) .. "/" .. show(rawget(t, 3))
      end
      local h, l = 0, table.concat(out, " ")
      for i = 1, #l do h = (h * 31 + l:byte(i)) % 1000000007 end
      print(body, key, mixed, h, out[5])
    end
  end
end

-- the same over the items of one table, which has the hole
local function row(name)
  local t = {}
  for i = 1, 40 do t[i] = i end
  if name == "floats" then for i = 1, 40 do t[i] = i + 0.5 end end
  if name == "hole" or name == "new" or name == "plainmt" then t[23] = nil; t[30] = nil end
  if name == "str" then t[23] = "23" end
  if name == "plainmt" or name == "fullnew" or name == "new" then mt(t, name ~= "plainmt") end
  return t
end
local loops = {
  "t[i] = i", "t[i] = i * 0.5", "t[i] = 7", "t[i] = 'k'", "t[i] = v", "s = s + t[4]; t[i] = i", "s = s + t[4]; t[i] = i * 0.5", "s = s + t[4]; t[i] = 7", "if t[4] then s = s + 1 end t[i] = v",
  "s = s + t[i]", "t[i] = t[i] + 1", "t[i] = t[i] * 0.5", "t[i] = t[41 - i]", "t[i], t[41 - i] = t[41 - i], t[i]", "if i == 20 then h(t) end t[i] = i", "if i == 20 then h(t) end t[i] = i * 0.5",
  "if i == 20 then h(t) end t[i] = 7", "if i == 20 then h(t) end t[i] = v", "if i == 20 then h(t) end t[23] = i", "if i == 20 then h(t) end t[23] = i * 0.5", "if i == 20 then h(t) end t[23] = v",
}
local late
local function h(t) if late then t[23] = nil; mt(t, late == 1) end end
for _, body in ipairs(loops) do
  local f = load("local v, h = ...; return function(t) local s = 0; for i = 1, 40 do " .. body .. " end return s end", "=r")("v", h)
  local out = {}
  for _, name in ipairs {"same", "floats", "hole", "plainmt", "new", "fullnew", "str", 1, 2} do
    late = math.type(name) and name or nil
    local warm, t = row("same"), row(name)
    late = nil; for _ = 1, 5 do f(warm) end
    late = math.type(name) and name or nil
    deep(12)
    local ok, s = pcall(f, t)
    out[#out + 1] = show(s) .. "/" .. show(rawget(t, 1)) .. "/" .. show(rawget(t, 23)) .. "/" .. show(rawget(t, 30)) .. "/" .. show(rawget(t, 40))
  end
  print(body, table.concat(out, " "))
end
