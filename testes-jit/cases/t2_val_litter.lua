-- Tables and strings that nobody needs are not made; a loop that waits for the collector with
-- them must end all the same.  And a weak table loses its fields also where it is not made
collectgarbage("incremental")  -- (else what got old by chance is not looked at any more)
local keep = {}
for i = 1, 5000 do keep[i] = {i} end
local done, n
local function arm ()
  done = false; n = 0
  setmetatable({}, {__gc = function () done = true end})
end
local function go () n = n + 1; return not done and n < 3000000 end
local function dead (x) local t = {x}; return x end
local function rare (x, y) local t = {x}; if y then keep = t end; return x end
local long = ("x"):rep(50)
local T = {
  function () while go() do local x = {} end end,
  function () local u; repeat u = {{}} until not go() end,
  function () repeat local s = tostring(n) .. n until not go() end,
  function () local s; repeat s = long .. long until not go() end,
  function () repeat dead(1) until not go() end,
  function () repeat rare(1, false) until not go() end,
  function () repeat for i = 1, 10 do local x = {i} end until not go() end,
  function () for i = 1, math.maxinteger do local x = {i}; if not go() then break end end end,
  function () for _ in function () return 1 end do local x = {}; if not go() then break end end end,
  function () repeat pcall(dead, 1) until not go() end,
  function ()
    local f; f = function () local x = {}; if go() then return f() end end
    f()
  end,
  function ()  -- (what it waits for was in a register that only tables get later)
    local n, fin, u = 0, false
    u = setmetatable({}, {__gc = function () fin = true end})
    repeat u = {}; n = n + 1 until fin or n > 3000000
    done = fin
  end,
  function ()
    local w = setmetatable({{}}, {__mode = "v"})
    done = false
    repeat local x = {} until w[1] == nil or not go()
    done = (w[1] == nil)
  end,
  function ()  -- (no way out but an error)
    local ok, e = pcall(function ()
      for i = 1, math.maxinteger do
        local t = {i}
        if done or n > 3000000 then error("x", 0) end
        n = n + 1
      end
    end)
    assert(not ok and e == "x")
  end,
  function ()  -- (nor here, with two loops of which none has many turns)
    local ok, e = pcall(function (m)
      for j = 1, m do
        for i = 1, m do
          local t = {i}
          if done then error("x", 0) end
        end
      end
    end, 30000)
    assert(not ok and e == "x")
  end,
  function () while go() do local x = assert({}) end end,  -- (made for 'assert', not used)
}
for r = 1, 4 do
  for i = 1, #T do
    arm(); T[i]()
    if not done then print("waits for ever", i) end
  end
end
-- what is in use counts as before
collectgarbage(); collectgarbage()
local m = collectgarbage("count")
for r = 1, 3 do arm(); T[1](); T[4]() end
collectgarbage(); collectgarbage()
print(math.abs(collectgarbage("count") - m) < 100)
-- with the collector stopped memory grows
collectgarbage("stop")
m = collectgarbage("count"); n = 0
while n < 3000000 and collectgarbage("count") < m + 300 do local t = {}; n = n + 1 end
print(n < 3000000)
collectgarbage("restart")
-- a 'for' without a way out, compiled for few turns, that then has very many
collectgarbage("incremental")
local function turns (a, b)
  for i = a, b do local t = {i}; if done then error("x", 0) end end
end
for r = 1, 200 do done = false; turns(1, 50) end
for _, a in ipairs{1, math.mininteger} do
  arm(); done = false
  setmetatable({}, {__gc = function () done = true end})
  print(pcall(turns, a, math.maxinteger))
end
