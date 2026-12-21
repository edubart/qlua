-- EQ of two tables / two full userdata: identity, no metatable, metatable
-- without __eq, __eq on the first or only on the second operand, the
-- metatable gaining __eq after the absence was cached, and nil sentinels
local case = dofile(arg[0]:match("^(.-)[^/]*$") .. "_harness.lua")

local function cmp (a, b)
  local r = {}
  for i = 1, 4 do
    r[#r + 1] = tostring(a == b) .. tostring(a ~= b)
    if a == b then r[#r + 1] = "y" else r[#r + 1] = "n" end
  end
  return table.concat(r, ",")
end

local calls = 0
local mteq = {__eq = function (x, y) calls = calls + 1; return x.v == y.v end}
local mtno = {__index = function () return 0 end}

case("tables plain", function (it)
  local a, b = {v = 1}, {v = 1}
  return cmp(a, b), cmp(a, a), cmp(a, nil), cmp(a, 1)
end)

case("tables mt without __eq", function (it)
  local a, b = setmetatable({v = 1}, mtno), setmetatable({v = 1}, mtno)
  return cmp(a, b), cmp(a, {v = 1}), cmp({}, b)
end)

case("tables __eq first", function (it)
  local a, b = setmetatable({v = it % 2}, mteq), {v = 1}
  local r = cmp(a, b)
  return r, calls
end)

case("tables __eq second", function (it)
  local a, b = {v = 1}, setmetatable({v = it % 2}, mteq)
  local r = cmp(a, b)
  return r, calls
end)

case("tables mt gains __eq", function (it)
  local mt = {}
  local a, b = setmetatable({v = 1}, mt), setmetatable({v = 1}, mt)
  local r1 = cmp(a, b)   -- caches the absence of __eq in mt
  mt.__eq = function () return it % 3 == 0 end
  local r2 = cmp(a, b)
  mt.__eq = nil
  local r3 = cmp(a, b)
  return r1, r2, r3
end)

case("tables __eq yields", function (it)
  local mt = {__eq = function (x, y) coroutine.yield("y") return true end}
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  local co = coroutine.wrap(function () return cmp(a, b) end)
  local s = {}
  for i = 1, 20 do local v = co(); s[#s + 1] = v; if v ~= "y" then break end end
  return table.concat(s, " ")
end)

case("userdata", function (it)
  local u1, u2 = io.stdout, io.stderr
  return cmp(u1, u2), cmp(u1, u1), cmp(u1, {}), cmp(u1, "x")
end)

case("mixed sentinel", function (it)
  local nilnode = {}
  local n = 0
  local x = {next = {next = nilnode}}
  local p = x
  while p ~= nilnode do n = n + 1; p = p.next end
  return n
end)
