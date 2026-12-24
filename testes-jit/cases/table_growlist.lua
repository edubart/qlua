-- SETLIST of a table without an array part (luaJ_h_growlist; points t1.list.*):
-- lists of all lengths, with none, one or more keys in the hash part, some of
-- them indices, and what 'pairs', '#' and the memory say.
local function show (t)
  local r = {}
  for k, v in pairs(t) do r[#r + 1] = tostring(k) .. "=" .. tostring(v); assert(#r < 999) end
  table.sort(r)  -- (the order depends on the seed of the hash)
  return #t .. ":" .. table.concat(r, " ")
end
local mk = {
  function (...) return {...} end,
  function (...) return {n = select("#", ...), ...} end,
  function (...) return {x = 1, y = 2, ...} end,
  function (...) return {x = 1, [2.5] = 2, z = 3, w = 4, v = 5, u = 6, q = 7, r = 8, s = 9, ...} end,
  function (...) return {[1] = "one", ...} end,
  function (...) return {[3] = "three", ...} end,
  function (...) return {[1] = "one", [2] = "two", ...} end,
  function (...) return {x = 1, y = 2, [2] = "two", ...} end,
  function (...) return {[0] = 0, x = 1, [20] = 20, ...} end,
  function (...) return {[2.0] = "two", ...} end,
  function (...) return {"a", ...} end,
  function (...) return {"a", "b", x = 1, ...} end,
  function (...) return {x = nil, ...} end,
  function (...) return {(select("#", ...))} end,
  function (...) return {table.unpack({...})} end,
}
local args = {{n = 0}, {1, n = 1}, {1, 2, n = 2}, {1, nil, 3, n = 3}, {nil, nil, n = 2},
  {1, 2, 3, 4, 5, n = 5}, {n = 70}, {n = 300}}
for i = 1, 70 do args[7][i] = i end
for i = 1, 300 do args[8][i] = i % 7 ~= 0 and i or nil end
local unpack = table.unpack
for r = 1, 3 do
  for i, f in ipairs(mk) do
    for j, a in ipairs(args) do
      local t = f(unpack(a, 1, a.n))
      print(i, j, show(t))
      t[#t + 1] = "more"; rawset(t, "new", true); t[1] = nil  -- (else later ones have room for it)
      print(show(t))
    end
  end
end
collectgarbage("stop")
for i, f in ipairs(mk) do
  local r = {}
  for j = 1, 8 do r[j] = 0; f(unpack(args[j], 1, args[j].n)) end
  for j, a in ipairs(args) do
    local b = collectgarbage("count")
    local t = f(unpack(a, 1, a.n))
    r[j] = (collectgarbage("count") - b) * 1024
  end
  print(i, unpack(r))
end
collectgarbage("restart")
for i = 1, 20000 do local t = mk[i % #mk + 1](i, i, i); assert(t ~= nil) end
