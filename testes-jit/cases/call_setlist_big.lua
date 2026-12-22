local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("call.setlist_big", function()
  local function m() return 7, 8, 9 end
  local t = {1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,
             31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,m()}
  return #t, t[58]
end)

