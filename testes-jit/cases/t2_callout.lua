-- tier 2 call-outs: calls, field accesses, length, concat, pow inside
-- register-cached loops; callees that read and change the caller's locals
-- (debug.getlocal/setlocal), raise errors, yield, set hooks, or return
-- values whose type changes mid-loop
local case = dofile((arg and arg[0] or ""):match("^(.-)[^/]*$") .. "_harness.lua")

local function A(i, j) local ij = i + j - 1; return 1.0 / (ij * (ij - 1) * 0.5 + i) end

-- spectralnorm shape: call + array read per element
case("av", function (it)
  local x = {}
  for k = 1, 20 do x[k] = (it % 3 == 0) and k or k + 0.5 end
  local s = 0
  for i = 1, 20 do
    local a = 0
    for j = 1, 20 do a = a + x[j] * A(i, j) end
    s = s + a
  end
  return s
end)

-- callee result type changes mid-loop (int, float, string, nil)
local cnt = 0
local function R(x)
  cnt = cnt + 1
  if cnt % 17 == 0 then return 0.25 elseif cnt % 23 == 0 then return "5"
  elseif cnt % 101 == 0 then return nil end
  return x
end
case("rtype", function (it)
  local s, f = 0, 1.5
  for i = 1, 40 do
    local v = R(i)
    s = s + v
    f = f * 1.0001 + i
  end
  return s, f
end)

-- callee reads and changes the caller's cached locals
local function peek(lv, idx, v)
  local name, val = debug.getlocal(lv, idx)
  if v ~= nil then debug.setlocal(lv, idx, v) end
  return val
end
case("setlocal", function (it)
  local a, b, acc = 1, 2.5, 0
  for i = 1, 30 do
    a = a + i; b = b * 0.5 + i
    if i % 7 == 0 then acc = acc + peek(2, 1) end
    if i == 11 then peek(2, 2, 0.75) end
    if i == 19 and it % 2 == 0 then peek(2, 1, 3.5) end
    if i == 23 and it % 3 == 0 then peek(2, 1, "x") end
  end
  return a, b, acc
end)

-- fields, length, concat, pow, not
case("fields", function (it)
  local o = {x = 1, y = 2.5, n = 0}
  local t = {1, 2, 3}
  local s, str = 0, ""
  for i = 1, 25 do
    o.x = o.x + i
    o.y = o.y * 1.5 - i
    s = s + #t + o.x ^ 2
    if i % 5 == 0 then str = str .. i end
    if not (i % 3 == 0) then o.n = o.n + 1 end
    if it > 30 and i == 13 then o.x = "1" end
    if it > 50 and i == 17 then o.y = {} end
  end
  return s, str, o.x, o.y ~= nil, o.n
end)

-- errors raised by call-outs keep messages and line numbers
case("error", function (it)
  local s = 0
  for i = 1, 20 do
    s = s + i * 2
    if i == 10 + it % 5 then local t = nil; s = s + t.x end
  end
  return s
end)
case("errcall", function (it)
  local f = (it % 2 == 0) and A or nil
  local s = 0.5
  for i = 1, 10 do s = s + i; if i > 4 then s = s + f(i, i) end end
  return s
end)

-- yields across a call-out inside a region
case("yield", function (it)
  local co = coroutine.wrap(function (n)
    local s, f = 0, 0.5
    for i = 1, n do
      s = s + i
      f = f + coroutine.yield(s) * 0.5
    end
    return s + f
  end)
  local r = co(12)
  local tot = 0
  for k = 1, 12 do tot = tot + r; r = co(k + (it % 3 == 0 and 0.5 or 0)) end
  return tot, r
end)

-- a hook set by a callee mid-loop, removed later
case("hook", function (it)
  local n = 0
  local s = 0
  for i = 1, 30 do
    s = s + i * 3
    if i == 10 then debug.sethook(function () n = n + 1 end, "", 1) end
    if i == 20 then debug.sethook() end
  end
  return s, n > 0
end)

-- closures capturing loop locals and called inside the loop
case("closure", function (it)
  local s = 0
  for i = 1, 20 do
    local x = i * 2
    local g = function () x = x + 1; return x end
    s = s + g() + x
  end
  return s
end)
