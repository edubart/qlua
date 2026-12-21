local vals = {1, -0.0, 1e100, 2^63, math.mininteger, 0.1, 1/3, "a\0b", string.rep("x", 39), string.rep("y", 41), "", 3.0, -1e-300}
local function cat3(a, b, c) return a .. b .. c end
local function cat2(a, b) return a .. b end
local function catk(a) return "pre" .. a .. 7 .. 1.5 .. "post" end
for rep = 1, 3 do
  local out = {}
  for i, a in ipairs(vals) do
    for j, b in ipairs(vals) do
      local s = cat3(a, b, a) out[#out+1] = #s .. ":" .. s:gsub("%z", "\\0")
      local s2 = cat2(a, b) out[#out+1] = tostring(s2 == tostring(a) .. tostring(b))
    end
    out[#out+1] = catk(a)
  end
  if rep == 3 then print(table.concat(out, "|")) end
end
-- long chain with a metamethod in the middle (concat of many values, partial results)
local mt = {__concat = function(a, b)
  local x = type(a) == "table" and "T" or a
  local y = type(b) == "table" and "T" or b
  return x .. "+" .. y end}
local o = setmetatable({}, mt)
local function chain(a, b, c, d, e, f) return a .. b .. c .. d .. e .. f end
for rep = 1, 40 do
  local r = chain(1, 2, o, 3, 4.5, "z")
  local r2 = chain(o, o, "a", o, 1, o)
  if rep == 1 or rep == 40 then print(r, r2, pcall(chain, 1, 2, {}, 3, 4, 5)) end
end
-- closures capturing loop vars, closed upvalues shared, upvalue writes after close
local fns = {}
local function mk(n)
  local shared = 0
  for i = 1, n do
    local j = i * 2
    fns[#fns+1] = function(d) shared = shared + d; j = j + 1; return i, j, shared end
    if i == 3 then break end
  end
  local w = 10
  while w < 13 do local k = w fns[#fns+1] = function() return k, shared end w = w + 1 end
  return function() return shared end
end
for rep = 1, 30 do fns = {} local g = mk(5)
  local res = {}
  for _, f in ipairs(fns) do res[#res+1] = table.concat({f(1)}, ",") end
  if rep == 1 or rep == 30 then print(table.concat(res, " "), g()) end
end
