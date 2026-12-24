-- loops over 'pairs' in regions ('lowpairs', tm_pnext): 'next' without a call,
-- the last node remembered in the site's cache.  Mutation points t2.next.*
local function str (x)
  local t = type(x)
  return (t == "table" or t == "function") and t or tostring(x)
end

-- loops of several kinds; the order must be that of 'next', which these take
-- from the C function
local function keys (t)
  local r, n, k = {}, 0, nil
  repeat
    local ok, nk = pcall(next, t, k)
    k = nk
    if k ~= nil then n = n + 1; r[n] = k end
  until k == nil
  return r
end
local loops = {
  function (t) local r, n = {}, 0
    for k, v in pairs(t) do n = n + 1; r[n] = k; r[-n] = v end
    return r, n end,
  function (t) local r, n = {}, 0
    for k in pairs(t) do n = n + 1; r[n] = k; r[-n] = t[k] end
    return r, n end,
  function (t) local r, n = {}, 0
    for k, v in next, t do n = n + 1; r[n] = k; r[-n] = v end
    return r, n end,
  function (t) local r, n = {}, 0
    for k, v in pairs(t) do n = n + 1; r[n] = k; r[-n] = v; t[k] = v end
    return r, n end,
  function (t) local r, n = {}, 0
    for k, v in pairs(t) do  -- another loop with the same table inside
      for _ in pairs(t) do n = n + 1; break end
      r[n] = k; r[-n] = v
    end
    return r, n end,
}
local function check (name, mk)
  local ok = true
  for _, f in ipairs(loops) do
    for _ = 1, 3 do
      local t = mk()
      local ks = keys(t)
      local r, n = f(t)
      ok = ok and n == #ks
      for i = 1, n do ok = ok and r[i] == ks[i] and r[-i] == t[ks[i]] and
                           math.type(r[i]) == math.type(ks[i]) end
    end
  end
  print(name, ok, #keys(mk()))
end
local f1, t1 = function () end, {}
local long = ("x"):rep(100)
for round = 1, 3 do
  check("empty", function () return {} end)
  check("array", function () local t = {}; for i = 1, 100 do t[i] = i * 2 end
                             return t end)
  check("floats", function () local t = {}; for i = 1, 70 do t[i] = i / 2 end
                              return t end)
  check("holes", function () local t = {}; for i = 1, 100 do t[i] = i end
                             for i = 1, 100, 3 do t[i] = nil end; return t end)
  check("strings", function () local t = {}
                               for i = 1, 100 do t["k" .. i] = i end
                               return t end)
  check("both", function () local t = {1, 2, 3, x = 4, y = 5, z = 6}
                            for i = 1, 40 do t[-i] = i end; return t end)
  check("kinds", function ()
    return {[true] = 1, [false] = 2, [1.5] = 3, [f1] = 4, [t1] = 5, [print] = 6,
            [long] = 7, [2^53] = 8, [-7] = 9, [math.huge] = 10, s = 11, 12, 13}
  end)
  check("removed", function () local t = {}
                               for i = 1, 60 do t["k" .. i] = i end
                               for i = 1, 60, 2 do t["k" .. i] = nil end
                               return t end)
end

-- keys are removed in the loop, and collected
do
  local function f (t, gc)
    local n, s = 0, 0
    for k, v in pairs(t) do
      n = n + 1; s = s + v
      t[k] = nil
      if gc and n % 5 == 0 then collectgarbage() end
    end
    return n, s, next(t)
  end
  for _, gc in ipairs{false, true, false, true} do
    local a, b = {}, {}
    for i = 1, 90 do a["key" .. i] = i; b[{}] = i end
    print("remove", f(a, gc))
    print("remove", f(b, gc))
  end
end

-- one loop for many tables, one inside the other (the node remembered is
-- that of another table)
do
  local function count (t, seen)
    local n = 0
    for k, v in pairs(t) do
      if type(v) == "table" then n = n + count(v) else n = n + v end
    end
    return n
  end
  local t = {a = 1, b = {c = 2, d = {3, 4, e = 5}, [0.5] = 6, [false] = 7}, 8}
  for i = 1, 20 do t["s" .. i] = {x = i, y = {z = i, i}, [i + 0.5] = {i}} end
  for _ = 1, 5 do print("nested", count(t)) end
  local function pairwise (a, b)  -- two tables by turns, at one site
    local ka, kb, r, n = nil, nil, {}, 0
    local function one (t, k)
      for x, y in next, t, k do return x, y end
    end
    repeat
      if ka ~= false then ka = one(a, ka); if ka == nil then ka = false end end
      if kb ~= false then kb = one(b, kb); if kb == nil then kb = false end end
      n = n + (ka and 1 or 0) + (kb and 100 or 0)
    until not ka and not kb
    return n
  end
  local a, b = {}, {}
  for i = 1, 30 do a["k" .. i] = i; b[i * 1.5] = i end
  for _ = 1, 4 do print("turns", pairwise(a, b)) end
end

-- types of the values that change; what is no table; an invalid key
do
  local function sum (t)
    local s = 0
    for k, v in pairs(t) do s = s + v end
    return s
  end
  local a, b, c = {}, {}, {}
  for i = 1, 80 do a["k" .. i] = i; b["k" .. i] = i + 0.5; c[i] = i end
  for _ = 1, 4 do print("types", sum(a), sum(c), sum(b)) end
  a.k7 = "9"; print("types", sum(a), pcall(sum, {1, 2, x = {}}) )
  local function over (t, k)
    local n = 0
    for x, y in next, t, k do n = n + 1 end
    return n
  end
  for _ = 1, 3 do print("over", over(a), over(c), over(c, 40)) end
  print("over", pcall(over, 5))
  print("over", pcall(over, "s"))
  print("over", pcall(over, a, "nokey"))
  print("over", pcall(over, a, 77))
  print("over", pcall(over, c, 1.5))
  print("over", over(a), over(c))
end

-- the node remembered: its key has the same bits, but not the same type
-- (t2.next.tag); or it lies far outside of the table (t2.next.size)
do
  local function over (t, k)
    local n = 0
    for x, y in next, t, k do n = n + 1 end
    return n
  end
  local t = {[105] = 1, [string.unpack("d", string.pack("i8", 105))] = 2}
  local first, n = next(t), 0
  for _ = 1, 200 do n = n + over(t) * 10 + over(t, first) end
  print("same bits", n)
  local small = {}
  for i = 1, 20 do small[i] = {a = 1, b = 2, c = 3} end
  local big = {}
  for i = 1, 300000 do big[i + 0.5] = i end
  n = 0
  for _ = 1, 3 do n = n + over(big) end
  big = nil; collectgarbage(); collectgarbage()
  for i = 1, 20 do n = n + over(small[i], "a") * 0 + over(small[i]) end
  print("far", n)
end

-- '__pairs', another iterator, 'pairs' of another meaning
do
  local mt = {__pairs = function (t)
    return function (_, k) k = (k or 0) + 1; if k < 5 then return k, k * 2 end end,
           t, nil
  end}
  local function sum (t)
    local s, n = 0, 0
    for k, v in pairs(t) do s = s + v; n = n + 1 end
    return s, n
  end
  local t = {}
  for i = 1, 50 do t["k" .. i] = i end
  for _ = 1, 4 do print("mt", sum(t)) end
  print("mt", sum(setmetatable({1, 2}, mt)))
  print("mt", sum(t))
  local old = pairs
  pairs = ipairs; print("mt", sum({3, 4, x = 5}))
  pairs = old; print("mt", sum(t))
end

-- the variables are captured; the stack of the coroutine is new
do
  local function caps (t)
    local fs = {}
    for k, v in pairs(t) do fs[#fs + 1] = function () v = v + 1; return v end end
    local s = 0
    for i = 1, #fs do s = s + fs[i]() + fs[i]() end
    return s
  end
  local t = {}
  for i = 1, 60 do t["k" .. i] = i end
  for _ = 1, 3 do print("capture", caps(t)) end
  print("coroutine", coroutine.wrap(function () return caps(t) end)())
  local co = coroutine.wrap(function ()
    for k, v in pairs(t) do coroutine.yield(v) end
    return "end"
  end)
  local s = 0
  for i = 1, 60 do s = s + co() end
  print("coroutine", s, co())
end
