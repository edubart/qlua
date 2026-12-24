-- Metamethods without C: the limit of '__index' chains, and yields with many
-- Lua frames between the metamethods that have to be found ('luaJ_mmunwind').
for _, n in ipairs{1, 12, 1998, 1999, 2000, 2001, 2012} do
  local t, f = {x = 7}, setmetatable({}, {__index = function (t, k) return k end})
  for i = 1, n do t = setmetatable({}, {__index = t}); f = setmetatable({}, {__index = f}) end
  local function get (t) return t.x end
  for i = 1, 60 do pcall(get, t); pcall(get, f) end
  print(n, pcall(get, t))
  print(n, pcall(get, f))
end

local function depth (d)  -- (tells the count of C calls)
  local ok, n = pcall(depth, d + 1)
  return ok and n or d
end
local mt, frames, inside = {}, 0, nil
local function down (n, f, ...)
  if n > 0 then local r = down(n - 1, f, ...); return r end
  return (f(...))
end
function mt.__add (a, n)
  if n == 0 then return inside() end
  if n % 3 == 0 then return select(2, pcall(down, frames, function () return a + (n - 1) end)) end
  return down(frames, function () return a[n - 1] end)
end
function mt.__index (t, n) local r = t + n; return r end
local o = setmetatable({}, mt)
for it = 1, 60 do
  frames = it % 4 * 30
  for _, levels in ipairs{0, 1, 4, 13} do
    inside = function ()
      local x = coroutine.yield(1) + coroutine.yield(2)
      if it % 5 == 0 then error("e" .. x) end
      if it % 7 == 0 then x = x + select(2, pcall(coroutine.yield, 3)) end
      return x
    end
    local co = coroutine.create(function ()
      depth(0)  -- (a new coroutine has no CallInfos: they go through C)
      local r = down(frames, function () return o + levels end)
      local r1, n = {pcall(function () return o + levels end)}, depth(0)
      return r, r1[1], r1[2], n
    end)
    local out = {}
    for i = 1, 40 do
      if coroutine.status(co) == "dead" then break end
      local r = table.pack(coroutine.resume(co, i))
      for j = 1, r.n do r[j] = tostring(r[j]) end
      out[#out + 1] = table.concat(r, " ")
    end
    print(it, levels, table.concat(out, ","), depth(0))
  end
end
