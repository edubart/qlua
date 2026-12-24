-- tier 2: a global that comes from the '__index' table of the environment is
-- another one after a store to the field '__index': the store has another name
-- than the global, but what is known of the global ends ('keyset', ljit_r_tr.c).
-- All that the stored table has is as before while the loop gets warm.
local USE = {"s = s + floor(q + 0.5)", "s = s + abs(q)", "assert(q) s = s + q",
             "for i, v in ipairs(t) do s = s + v * 0.5 end"}
local STORE = {"C.__index = B", "C[IX] = B", "getmetatable(E).__index = B",
               "local _ENV = C; __index = B2", "setmetatable(E, {__index = B})"}
for _, st in ipairs(STORE) do for _, use in ipairs(USE) do
  local A = {floor = math.floor, abs = math.abs, ipairs = ipairs, assert = assert}
  local B = {}
  for k, v in pairs(A) do B[k] = v end
  local C = {__index = A, B2 = B}
  local E = setmetatable({}, C)
  local f = load([[local B, C, E, IX, setmetatable, getmetatable = ...
  return function (at, t) local s = 0
    for q = 1, 100 do
      ]] .. use .. [[; if q == at then ]] .. st .. [[ end; ]] .. use .. [[

    end
    return s end]], "=w", "t", E)(B, C, E, "__index", setmetatable, getmetatable)
  local t = {1, 2, 3}
  for r = 1, 60 do
    f(r % 3 == 0 and 50 or 0, t); C.__index = A; setmetatable(E, C)
  end
  B.floor = function () return 1000 end
  B.abs = B.floor
  B.ipairs = function () return next, {5, 6, 7} end
  B.assert = function () error("other", 0) end
  print(st, use, pcall(f, 50, t))
end end

-- the item's variable is a copy of the index when the next item is loaded
-- ('lowipairs'; without its guard only the self-check, -DLUAJ_T2CHECK, sees it)
local function copy (t) local s = 0.0
  for q = 1, 4 do
    for i, v in ipairs(t) do s = s * 0.5 + v * v; v = i; s = s + v end
  end
  return s end
for _ = 1, 100 do copy{0.5, 1.5, 2.5} end
print(copy{0.5, 1.5, 2.5}, copy{1, 2.5}, copy{3})

-- the environment has an '__index' function: what it gives depends on fields,
-- items and upvalues, and the calls are counted
local calls = 0
local sel, arr = {x = 1}, {1, 2}
local two = {abs = function (x) return 1000 end, floor = function () return 2000 end, ipairs = function () return next, {5, 6} end, math = {floor = function () return 3000 end}}
local one = {abs = math.abs, floor = math.floor, ipairs = ipairs, math = {floor = math.floor}}
local up = 1
for _, how in ipairs{"sel.x = 2", "arr[1] = 2", "up2()", "sel['x'] = 2", "u = 2"} do
 for _, use in ipairs{"s = s + abs(-q)", "s = s + floor(q + 0.5)", "s = s + math.floor(q + 0.5)", "for i, v in ipairs(t) do s = s + v end"} do
  calls = 0
  local env = setmetatable({}, {__index = function (t, k) calls = calls + 1
    return (sel.x == 2 or arr[1] == 2 or up == 2) and two[k] or one[k] end})
  local f = load([[local sel, arr, up2 = ...; local u = 1
   return function (at, t) local s = 0
    for q = 1, 60 do ]] .. use .. "; if q == at then " .. how .. " end; " .. use .. [[ end
    return s end]], "=k", "t", env)(sel, arr, function () up = 2 end)
  local r = {}
  for n = 1, 40 do r[#r + 1] = f(n % 3 == 0 and 30 or 0, {1, 2, 3}); sel.x = 1; arr[1] = 1; up = 1 end
  print(how, use, calls, table.concat(r, " "))
 end end
