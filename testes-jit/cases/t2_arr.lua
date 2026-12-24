-- the address of the array of a table whose items a loop knows is in a
-- register: whatever gives the slot another table, or the table another
-- array, between two of its uses
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local N <const> = 40
local function floats (n, k) local t = {}; for i = 1, n do t[i] = i * k end return t end
local function sum (t) local s = 0.0; for i = 1, #t do s = s * 1.0009765625 + t[i] end return s end
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%.15g", t[i]) or tostring(t[i]) end
  return table.concat(t, " ")
end

-- a slot gets another table with known items: an assignment on some
-- iterations, on all, a swap, through a third variable, in an inner loop
case("other", function (it)
  local function f (a, b, n)
    local s = 0.0
    for i = 1, n do
      s = s * 0.5 + a[i] - b[i] * 0.25
      if i == 17 then a = b end
      s = s + a[i]; a[i] = s * 0.125
    end
    return s
  end
  local a, b = floats(N, 0.5), floats(N, -2.0)
  return show(f(a, b, N), sum(a), sum(b))
end)
case("copy", function ()
  local function f (a, b, n)
    local s = 0.0
    for i = 1, n do
      local x, y = a[i], b[i]
      a = b
      s = s * 0.5 + x + y * 0.25 + a[i]
      a[i] = s
    end
    return s
  end
  local a, b = floats(N, 0.5), floats(N, -2.0)
  return show(f(a, b, N), sum(a), sum(b))
end)
case("swap", function ()
  local function f (a, b, c, n)
    local s = 0.0
    for i = 1, n do
      s = s * 0.5 + a[i] - b[i] * 0.25 + c[i]
      a, b = b, a
      a[i] = s; b[i] = b[i] + s * 0.5
      local t = c; c = a; a = t
    end
    return s
  end
  local a, b, c = floats(N, 0.5), floats(N, -2.0), floats(N, 1.25)
  return show(f(a, b, c, N), sum(a), sum(b), sum(c))
end)
case("nest", function ()
  local function f (m, n)
    local s = 0.0
    for r = 1, 4 do
      local a, b = m[r], m[r % 4 + 1]
      for i = 1, n do a[i] = a[i] + b[i] * 0.5 end
      a, b = b, m[1]
      for i = 1, n do s = s * 0.5 + a[i]; b[i] = b[i] - a[i] * 0.25 end
      b = a
      for i = 2, n do s = s + b[i] end
    end
    return s
  end
  local m = {floats(N, 0.5), floats(N, -2.0), floats(N, 1.25), floats(N, 0.1)}
  return show(f(m, N), sum(m[1]), sum(m[2]), sum(m[3]), sum(m[4]))
end)

-- the array is replaced: by an append, by many hash keys, by the library, by a
-- metamethod, through another name, in a callee; the old one is freed and its
-- memory used again
local ways = {
  function (t, n) t[n + 1] = 0.25 end,
  function (t, n) for i = n + 1, 3 * n do t[i] = 0.25 end end,
  function (t) for i = 1, 100 do t["k" .. i] = i end end,
  function (t) table.insert(t, 0.5) end,
  function (t) table.move(t, 1, #t, 2) end,
  function (t, n) rawset(t, n + 1, 0.25); rawset(t, n + 2, 0.25) end,
  function (t, n) t[n + 1] = 0.25; for _ = 1, 20 do floats(n, 9.0) end; collectgarbage() end,
  function (t, n) for i = 5, n do t[i] = nil end; t.x = 1; t.y = 1; for i = 5, n do t[i] = i * 0.75 end end,
}
for w, way in ipairs(ways) do
  for _, at in ipairs{1, 2, 20} do
    case("resize " .. w .. " " .. at, function (it)
      local mt = setmetatable({}, {__len = function (x) way(x.t, N) return 0 end})
      local function f (a, b, n)
        local s, u = 0.0, a
        for i = 1, n do
          s = s * 0.5 + a[i] + b[i] * 0.25
          if i == at then way(a, n) end
          a[i] = s; s = s + a[i] + b[i]
        end
        for i = 1, n do
          s = s * 0.5 + a[i] - b[i]
          if i == at then mt.t = b; s = s + #mt end
          b[i] = s; a[i] = a[i] + 1.5
        end
        for i = 1, n do
          s = s * 0.5 + a[i]
          if i == at then u[n + 3] = 1.5; u[n + 4] = 1.5; u[i + n + 5] = 2.5 end
          a[i] = s * 0.5 + b[i]
        end
        return s
      end
      local a, b = floats(N, 0.5), floats(N, -2.0)
      return show(f(a, b, N), sum(a), sum(b))
    end)
  end
end

-- a callee, inlined, has its own names for the tables
case("inlined", function ()
  local function add (x, y, i) local v = x[i] + y[i]; x[i] = v * 0.5; return v end
  local function f (a, b, n)
    local s = 0.0
    for i = 1, n do
      s = s * 0.5 + add(a, b, i) + add(b, a, i) * 0.5
      local t = a; a = b; b = t
      s = s + a[i]
    end
    return s
  end
  local a, b = floats(N, 0.5), floats(N, -2.0)
  return show(f(a, b, N), sum(a), sum(b))
end)

-- more tables than there are registers or numbers for them
case("many", function ()
  local function f (a, b, c, d, e, n)
    local s = 0.0
    for r = 1, 3 do
      for i = 1, n do
        a[i] = b[i] + c[i] * 0.5; d[i] = e[i] - a[i] * 0.25; s = s * 0.5 + d[i] + b[i]
      end
      for i = 1, n do e[i] = e[i] * 0.5 + a[i] end
      a, e = e, a
    end
    return s
  end
  local t = {}
  for k = 1, 5 do t[k] = floats(N, k - 2.5) end
  local s = f(t[1], t[2], t[3], t[4], t[5], N)
  return show(s, sum(t[1]), sum(t[2]), sum(t[3]), sum(t[4]), sum(t[5]))
end)

-- setlocal from a hook, and a yield, in the loop
case("setlocal", function ()
  local other = floats(N, 7.5)
  local function f (a, n)
    local s = 0.0
    for i = 1, n do
      s = s * 0.5 + a[i]
      if i == 20 then debug.sethook(function () debug.sethook(); debug.setlocal(2, 1, other) end, "l") end
      s = s + a[i]
    end
    return s
  end
  return show(f(floats(N, 0.5), N))
end)
case("yield", function ()
  local a = floats(N, 0.5)
  local co = coroutine.wrap(function (n)
    local s = 0.0
    for i = 1, n do s = s * 0.5 + a[i]; if i % 10 == 0 then coroutine.yield(s) end; a[i] = s end
    return s
  end)
  local r = {co(N)}
  for k = 1, 4 do for i = N + 1, N + k * 40 do a[i] = 0.5 end; r[#r + 1] = co() end
  return show(table.unpack(r))
end)
