-- a finalizer that runs after a store compiled as in tier 1 asks for the line of
-- the loop it stopped
collectgarbage("incremental")
collectgarbage("param", "pause", 100)
local bad, seen = 0, 0
local lo, hi
local fin = function()
  for i = 2, 4 do
    local d = debug.getinfo(i, "lS")
    if d and d.linedefined == lo then
      seen = seen + 1
      if d.currentline > 0 and (d.currentline < lo or d.currentline > hi) then bad = bad + 1 end
    end
  end
end
local mt = {__gc = fin}
local function f(n)
  local w = setmetatable({}, {__mode = "v"})
  local keys = {"a", "b", "c", "d"}
  for i = 1, n do
    local t = {}
    t[keys[i % 4 + 1]] = i
    t[mt] = i
    w[i % 7 .. "k"] = t
    if i % 8 == 0 then setmetatable({}, mt) end
  end
end
local d = debug.getinfo(f, "S")
lo, hi = d.linedefined, d.lastlinedefined
for i = 1, 60 do f(200) end
print(bad, seen > 0)
