-- the names of fields that a function's tables get later are kept as long as
-- the function, not longer ('morekeys')
local function count ()
  collectgarbage(); collectgarbage()
  local n = 0
  for k, v in pairs(debug.getregistry()) do  -- ('luaJ_own')
    if type(k) == "userdata" and type(v) == "table" then
      for _ in pairs(v) do n = n + 1 end
    end
  end
  return n
end
local before, fs = count(), {}
for i = 1, 50 do
  local f = load(("return function (v) local t = {} t.fld_%d = v " ..
                  "t.other_%d = v return t end"):format(i, i))()
  for j = 1, 100 do assert(f(j)["other_" .. i] == j) end
  fs[i] = f
end
print(count() >= before)
fs = nil
print(count() <= before + 1)  -- (one: the table of functions that calls found, 'newfns')
