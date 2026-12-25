-- fuzzgen_vstore.lua SEED: loops that store values of any type into items and
-- fields of outer tables and into outer variables, and read them again
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local function show (v)
  if type(v) == "table" then return "{" .. tostring(rawget(v, 1)) .. " " .. tostring(rawget(v, "x")) .. "}" end
  if type(v) == "function" then return "f" end
  return math.type(v) == "float" and ("%.14g"):format(v) .. "f" or tostring(v)
end
local function all (...) local t = table.pack(...); for i = 1, t.n do t[i] = show(t[i]) end return table.concat(t, " ") end
local function num (v) return math.type(v) and v or v and 1 or 0 end
local long = ("l"):rep(50)
local function list (k)
  local t = {}
  for i = 1, 40 do t[i] = k == 1 and i or k == 2 and i + 0.5 or k == 3 and "s" .. i or k == 4 and {i, x = i} or i % 2 == 0 end
  return t
end
]]
local kinds = {"1", "2.5", "'s'", "long", "true", "false", "nil", "print", "{i, x = i}", "i", "i * 0.5", "v", "v", "i % 3 == 0"}
for f = 1, 3 do
  local lines, depth, names = 0, 0, {"i", "k"}
  local function tab () return pick{"A", "B", "A", "O.t"} end
  local function at () return pick{"i", "i + 1", "k", "2", "i % 7 + 1", names[R(#names)], "k + i % 2"} end
  local function place ()
    local k = R(10)
    return k <= 5 and tab() .. "[" .. at() .. "]" or k <= 8 and pick{"O", "Q"} .. pick{".x", ".y", ".z"} or pick{"u1", "u2"}
  end
  local function value () return percent(35) and place() or percent(20) and "s" or kinds[R(#kinds)] end
  local block
  local function stat ()
    lines = lines + 1
    local k = R(20)
    if k <= 8 then w(place() .. " = " .. value())
    elseif k <= 10 then w("local x = " .. place() .. "; if x == " .. value() .. " then s = s + 1 end")
    elseif k <= 12 then w("if " .. place() .. " then s = s + i else s = s - 1 end")
    elseif k == 13 then w("s = s * 0.5 + num(" .. place() .. ")")
    elseif k == 14 then w("s = s + #" .. pick{"A", "B"})
    elseif k == 18 then
      local v = pick{"C", "D"}
      w(pick{v .. "[#" .. v .. " + 1] = " .. value(), "p = p + 1; " .. v .. "[p] = " .. value(), v .. "[i] = " .. value(),
        "if p > 0 then s = s + num(" .. v .. "[p]); " .. v .. "[p] = nil; p = p - 1 end", v .. " = {}; p = 0", "s = s + #" .. v .. " + num(" .. v .. "[1])"})
    elseif k <= 17 and depth < 3 then
      depth = depth + 1
      w("if " .. pick{"i % 3 == 0", "i == 7", "i < 4", "s > 5", "i % 2 == 0"} .. " then"); block(3)
      if chance(2) then w "else"; block(3) end
      w "end"; depth = depth - 1
    elseif k <= 19 and depth < 2 and lines < 14 then
      local v = "j" .. lines
      depth = depth + 1; names[#names + 1] = v
      w(("for %s = %s do"):format(v, pick{"1, 4", "i, i + 2", "5, 2, -1"})); block(4); w "end"
      names[#names] = nil; depth = depth - 1
    else w("s = s + 1") end
  end
  function block (n) for _ = 1, R(n) do stat() end end
  w("local f" .. f .. " do local u1, u2 = " .. pick{"1, 's'", "0.5, {}", "true, 2"})
  w("f" .. f .. " = function (A, B, O, Q, n, k, v) local s, p, C, D = 0, 0, {}, {}")
  w("for i = " .. pick{"1, n", "1, n", "n, 1, -1"} .. " do"); block(7); w "end"
  w("return s, u1, u2, p, #C, C[1], C[2], C[3], C[p], C[#C], D[1], D[2], D[3], D[p], D[#D] end end")
end
for f = 1, 3 do
  w(("do local A, B = list(%d), list(%d)"):format(R(5), R(5)))
  w(("local O, Q = {x = %s, y = 2, z = %s, t = A}, {x = 1.5, y = 'q', z = 3, t = B}"):format(pick{"1", "'s'", "{}", "false"}, pick{"0.5", "long", "1"}))
  w(("for turn = 1, %d do local v = (%s)"):format(R(6, 10), pick{"1", "'v'", "{9}", "turn", "turn % 2 == 0 and 1 or 0.5", "turn > 6 and 's' or 2"}))
  w(("if turn == %d then A = %s end"):format(R(3, 7), pick{"B", "list(3)", "list(1)", "setmetatable(list(1), {__index = function (_, k) return 7 end})"}))
  w(("print(all(pcall(f%d, A, B, O, Q, %d, turn %% 4 + 1, v)))"):format(f, R(8, 30)))
  w("print(all(table.unpack(A, 1, 34))); print(all(table.unpack(B, 1, 34))); print(all(O.x, O.y, O.z, Q.x, Q.y, Q.z)) end end")
end
finish()
