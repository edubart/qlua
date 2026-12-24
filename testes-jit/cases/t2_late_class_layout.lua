-- new objects of the class K[i] in a hot loop; late the class has another layout, or misses what the loop uses
local function class(more)
  local C = {k = 3}; C.__index = C
  function C:get() return self.v end
  function C.__add(a, b) return a.v + b end
  function C.__sub(a, b) return a - b.v end
  if more then more(C) end
  return C
end
local late = {
  same = function() return class() end, bigger = function() return class(function(C) for i = 1, 20 do C["f" .. i] = i end end) end,
  other = function() return {a = 1, b = 2, c = 3, d = 4, e = 5} end, ints = function() return {[10] = 1, [20] = 2, [30] = 3, [40] = 4, [50] = 5} end,
  small = function() return {__index = {get = function() return "small" end}} end, bigindex = function() local I = class(function(C) for i = 1, 20 do C["f" .. i] = i end end); return class(function(C) C.__index = I end) end,
  otherindex = function() return class(function(C) C.__index = {a = 1, b = 2, c = 3, d = 4, e = 5} end) end, fnindex = function() return class(function(C) C.__index = function() return function() return "fn" end end end) end,
  noget = function() return class(function(C) C.get = nil end) end, noadd = function() return class(function(C) C.__add = nil end) end, cadd = function() return class(function(C) C.__add = rawequal; C.get = rawlen end) end,
  otheradd = function() return class(function(C) C.__add = function(a, b) return "other" end end) end, numadd = function() return class(function(C) C.__add = 5; C.get = 5 end) end,
  gc = function() return class(function(C) C.__gc = function() end end) end, protected = function() return class(function(C) C.__metatable = "no" end) end, mode = function() return class(function(C) C.__mode = "k" end) end,
  none = function() return nil end, number = function() return 7 end,
}
local names = {}
for k in pairs(late) do names[#names + 1] = k end
table.sort(names)
local bodies = {
  "r = r + setmetatable({v = i}, C):get()", "r = setmetatable({v = i}, C) + 1", "r = 1 - setmetatable({v = i}, C)", "local o = setmetatable({v = i}, C); r = o:get() + (o + 1)", "local o = setmetatable({v = i}, C); r = o.k",
  "local o = setmetatable(Y[i], C); r = o:get()", "local o = setmetatable({}, C); o.v = i; r = o + 1", "local o = setmetatable({v = i}, C); keep[1] = o; r = o:get()", "keep[1] = setmetatable(Y[i], C); r = i",
}
local function show(v) return type(v) == "table" and "T" .. tostring(rawget(v, "v")) or (tostring(v):gsub("^[^:]*:%d+: ", "")) end
for _, body in ipairs(bodies) do
  for _, name in ipairs(names) do
    local C, K, Y, keep = class(), {}, {}, {}
    for i = 1, 60 do K[i] = C; Y[i] = {v = i} end
    local f = load(([[local K, Y, keep = ...
      return function(from, n) local r = 0; for i = from, n do local C = K[i]; BODY end return r end]]):gsub("BODY", body), "=f")(K, Y, keep)
    f(1, 30); for i = 1, 30 do Y[i] = {v = i} end f(1, 30); f(31, 36)
    K[43] = late[name](); K[51] = K[43]; K[52] = K[43]
    if name == "none" then Y[44] = 7; Y[55] = "s" end
    local out = {}
    for from = 37, 55, 6 do out[#out + 1] = show(select(2, pcall(f, from, from + 5))) .. " " .. show(keep[1]) end
    print(body, name, table.concat(out, ", "))
  end
end
