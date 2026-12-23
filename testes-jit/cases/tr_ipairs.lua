-- tier 2: loops over 'ipairs' in regions ('lowipairs', ljit_r_tr.c; tm_ipnext,
-- tr_noclose; points t2.ip.*, t2.close.*, t2.bi.ccalls, t2.fact.name)
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "table" or tostring(t[i]) end
  print(table.concat(t, " "))
end
local SUM = [[
return function (t, ...) local s, n = 0.0, 0
  for i, v in ipairs(t) do s = s * 0.5 + v; n = i end
  return s, n end]]
local ROWS = [[
return function (t, k) local s, n = 0, 0
  for q = 1, 2 do for i, v in ipairs(t) do
    if i == k then if k == 2 then t[3] = nil elseif k == 3 then t[4] = {40} end end
    for j, x in ipairs(v) do s = s + x * j end n = n + i end end
  return s, n end]]
local function warm(src, ...)
  local f = load(src, "=f")()
  for _ = 1, 4 do f(...) end
  return f
end

-- no table (t2.ip.table): the loop is entered with one, which the body replaces
for _, x in ipairs{7, 2.5, "str", true, false} do
  show(pcall(warm(SUM, {1.5, 2.5}), x))
end
show(pcall(warm(SUM, {1.5, 2.5})))
debug.setmetatable(0, {__index = function (n, i) if i <= n then return i * 0.5 end end})
for _, x in ipairs{3, 4.5} do show(pcall(warm(SUM, {1.5, 2.5}), x)) end
debug.setmetatable(0, nil)

-- a metatable that has more items (t2.ip.meta), or none
for _, mt in ipairs{{__index = {1, 2, 3, 4.5, 5}}, {}, {__index = {}},
                    {__index = function (t, i) return i < 6 and i or nil end},
                    {__index = function (t, i) error("no " .. i) end}} do
  show(pcall(warm(SUM, {1.5, 2.5}), setmetatable({0.5, 1.5}, mt)))
  show(pcall(warm(SUM, {1.5, 2.5}), setmetatable({}, mt)))
end

-- items in the hash part (t2.ip.hash)
do
  local h = {1.5, 2.5, 3.5, a = 1, b = 2, c = 3}   -- (a free node)
  h[4] = 4.5
  show(warm(SUM, {1.5, 2.5})(h))
  h = {}
  for i = 9, 1, -1 do h[i] = i + 0.5 end
  show(warm(SUM, {1.5, 2.5})(h)); h[5] = nil; show(warm(SUM, {1.5, 2.5})(h))
  h = {1.5, 2.5, nil, 4.5}; show(warm(SUM, {1.5, 2.5})(h))
end

-- other types of items, late; tables that change under the loop
for _, t in ipairs{{1, 2, 3}, {1, 2.5, 3}, {1.5, "2", 3.5}, {1.5, {}, 1}, {}} do
  show(pcall(warm(SUM, {1.5, 2.5}), t))
end
for k = 1, 4 do
  local t = {{1, 2}, {3}, {4, 5, 6}, {7.5}}
  show(pcall(warm(ROWS, {{1, 2}, {3}, {4, 5, 6}, {7.5}}, 0), t, k))
end

-- closures and to-be-closed variables end with the loop (t2.close.*)
local UPV = [[
return function (t, at) local fs, s = {}, 0
  for q = 1, 12 do
    for i, v in ipairs(t) do
      local w = v
      if q >= at then fs[#fs + 1] = function (d) w = w + d; return w end end
      s = s + w
    end
  end
  for i = 1, #fs do s = s * 0.5 + fs[i](1) + fs[i](1) end
  return s end]]
do local f = warm(UPV, {1, 2, 3}, 100); for k = 1, 3 do show(f({1, 2, 3}, 13 - k)) end end
local TBC = [[
local log = ...
return function (t, c, ...) local s = 0
  for q = 1, 3 do
    for i, v in ipairs(t) do
      do local x <close> = c; s = s + v end
      if i == 2 then break end
    end
    for i, v in next, t, nil, c do s = s + v; if i == 2 then break end end
  end
  return s, #log end]]
do
  local log = {}
  local f = load(TBC, "=c")(log)
  for _ = 1, 4 do show(f({1, 2, 3}, nil)) end
  local c = setmetatable({}, {__close = function () log[#log + 1] = 1 end})
  show(f({1, 2, 3}, c)); show(f({1, 2, 3}, nil)); show(f({1, 2, 3}, c))
end

-- the calls of the iterator count as C calls (t2.bi.ccalls): the depth at which
-- they overflow the C stack is that of stock
do
  local src = [[
  local depth, two = 0, {1, 2}
  local function g (t, s) for i, v in ipairs(t) do s = s + v end return s end
  local function f (n)
    g(two, 0); depth = n
    return pcall(f, n + 1)
  end
  for i = 1, 9 do g(two, 0) end
  return function () f(1); return depth end]]
  local run = load(src)()
  local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end
  deep(900)  -- (else there are no CallInfos up there, which is looked at too)
  show("depth", run()); show("depth", run())
end

-- 'ipairs' is something else, late: in the call, and by name between two loops
-- ('t2.fact.name': a store by the name 'ipairs' ends what is known of it)
local NAME = [[
local E, other = ...; local _ENV = E
return function (t, at) local s = 0
  for q = 1, 8 do
    for i, v in ipairs(t) do s = s + v end
    E.x = t
    if q == at then E.ipairs = other end
    s = s * 2
    for i, v in ipairs(t) do s = s + v end
  end
  return s end]]
for _, other in ipairs{function (t) return ipairs{100, 200} end, next, 7, false} do
  local E = {ipairs = ipairs, z = 1}
  local f = load(NAME, "=n")(E, other)
  for _ = 1, 3 do f({1, 2, 3}, 0) end
  show(pcall(f, {1, 2, 3}, 4)); show(pcall(f, {1, 2, 3}, 4))
end

-- the index is a variable that only the debug library can set
local IDX = [[
return function (t, at, to) local s = 0
  for i, v in ipairs(t) do
    s = s * 2 + v
    if i == at then local k = 1; while debug.getlocal(1, k) ~= "i" do k = k + 1 end debug.setlocal(1, k, to) end
  end
  return s end]]
for _, to in ipairs{4, 4.0, "4", 4.5, "x", -1, math.maxinteger, math.mininteger} do
  show(pcall(warm(IDX, {1, 2, 3, 4, 5, 6}, 0), {1, 2, 3, 4, 5, 6}, 2, to))
end

-- a body without an instruction (the loop's poll leaves for the TFORCALL)
local EMPTY = [[
return function (t) local x = 0
  for q = 1, 3 do for i, v in ipairs(t) do end; for i in ipairs(t) do end; x = x + q end
  return x end]]
show(warm(EMPTY, {1, 2, 3})({4, 5, 6, 7})); show(pcall(warm(EMPTY, {1, 2, 3}), nil))
