local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("debug.getinfo_tail", function()
  local function leaf() local i = debug.getinfo(1, "t"); return i.istailcall end
  local function mid() return leaf() end
  return mid(), (function() local r = leaf(); return r end)()
end)

