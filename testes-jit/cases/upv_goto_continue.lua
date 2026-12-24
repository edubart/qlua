local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("upv.goto_continue", function()
  local fs = {}
  for i = 1, 3 do
    local v = i
    if v == 2 then goto cont end
    fs[#fs + 1] = function() return v end
    ::cont::
  end
  return fs[1](), fs[2]()
end)
