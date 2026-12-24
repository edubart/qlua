-- In the middle of an inlined function, a metamethod that is a C function (a
-- coroutine) makes an upvalue of that function another variable
-- (debug.upvaluejoin).  A check at the call alone is not enough: the code goes on
-- after such an instruction.  Each kind gets a loop of its own.
local src = [[
local O
local cnt = {n = 0}
local function run(op)
  local a, b, A, B = 1, 1000, {v = 1, w = 1}, {v = 1000, w = 1}
  local f, armed = nil, false
  local function g () return b, B end
  W = nil
  local w = coroutine.wrap(function ()
    while true do
      if armed then
        for k = 1, 9 do
          local n = debug.getupvalue(f, k)
          if n == "a" then debug.upvaluejoin(f, k, g, 1) end
          if n == "A" then debug.upvaluejoin(f, k, g, 2) end
        end
      end
      coroutine.yield(1)
    end
  end)
  local o = setmetatable({}, {__add = w, __index = w, __len = w, __concat = w,
    __unm = w, __eq = w, __lt = w, __newindex = w})
  local o2 = setmetatable({}, getmetatable(o))
  O = o
  setmetatable(_ENV, op == 12 and {__index = w} or nil)
  if op == 9 then f = function (x) local u = a + A.v; local t = O.foo; return u + a + A.v end
  elseif op == 10 then f = function (x) local u = a + A.v; O.foo = u; return u + a + A.v end
  elseif op == 11 then f = function (x) local u = a + A.v; local t = O[x]; return u + a + A.v end
  elseif op == 12 then f = function (x) local u = a + A.v; local t = zork; return u + a + A.v end
  elseif op == 1 then f = function (x) local u = a; local t = x + 1; return u + t + a + A.v end
  elseif op == 2 then f = function (x) local u = a + A.v; local t = x.foo; return u + t + a + A.v end
  elseif op == 3 then f = function (x) local u = a + A.v; local t = #x; return u + t + a + A.v end
  elseif op == 4 then f = function (x) local u = a + A.v; local t = x .. "a"; return u + t + a + A.v end
  elseif op == 5 then f = function (x) local u = a + A.v; local t = x == o2; return u + a + A.v end
  elseif op == 6 then f = function (x) local u = a + A.v; x.foo = 1; return u + a + A.v end
  elseif op == 7 then f = function (x) local u = a + A.v; local t = o.foo; return u + t + a + A.v end
  elseif op == 8 then f = function (x) local u = a + A.v; local t = x[u]; return u + t + a + A.v end
  end
  local s = 0
  for i = 1, 400 do
    if i == 300 then armed = true end
    local z = i * 3 % 7; z = z * z + i; z = z ~ 5; s = s + z + f(o)
    if i == 300 then armed = false; print(op, "at", i, s) end
  end
  print(op, s)
end
run(...)
]]
for op = 1, 12 do
  assert(load(src))(op)
  setmetatable(_ENV, nil)
end
