local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("call.multret", function()
  local function m() return 1, 2, 3 end
  local t = {m(), m()}; local u = {m(), (m())}
  return #t, #u, select("#", m(), m()), (select(2, m()))
end)
