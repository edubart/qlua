-- metamethods below a pcall that catches an error: in a coroutine it goes to
-- lua_resume, which drops the C frames of all calls, those of the metamethods
-- that are still running too; the count of C calls starts again
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot = M.hot
local how
local ways = {
  plain = function () error("e", 0) end,
  gsub = function () return (string.gsub("x", "x", function () error("e", 0) end)) end,
  sort = function () table.sort({3, 2, 1}, function () error("e", 0) end) end,
  nested = function (o) return o + 1 end,
  close = function ()
    local x <close> = setmetatable({}, {__close = function () error("c", 0) end})
    error("e", 0)
  end,
  yield = function () coroutine.yield(1); error("y", 0) end,
  memory = function () return ("x"):rep(1 << 40) end,
}
local depth = 0
local MT = {}
MT.__add = function (o, k)
  depth = depth + 1
  if depth > 3 then depth = depth - 1; error("deep", 0) end
  local ok, e = pcall(how, o)
  depth = depth - 1
  return k + (ok and 1 or #tostring(e) % 7)
end
MT.__index = function (o, k)
  local ok, e = pcall(how, o)
  return ok and 1 or 2
end
MT.__lt = function (a, b) return not pcall(how, a) end
local function work (o, n)
  local s = 0
  for i = 1, n do
    s = s + (o + i) + o.field
    if o < o then s = s + 1 end
  end
  return s
end
local function runs (f, ...)
  local co = coroutine.create(f)
  local n, r = 0, table.pack(coroutine.resume(co, ...))
  while coroutine.status(co) == "suspended" do
    n = n + 1
    r = table.pack(coroutine.resume(co))
  end
  return n, table.unpack(r, 1, r.n)
end
-- how deep C calls can go afterwards tells their count
local function room (d)
  local ok, n = pcall(function () return room(d + 1) end)
  return ok and n or d
end
for _, k in ipairs{"plain", "gsub", "sort", "nested", "close", "yield", "memory"} do
  how = ways[k]
  local o = setmetatable({}, MT)
  if k ~= "yield" then hot(k .. " main", function () return work(o, 5) end) end
  hot(k .. " co", function () return runs(work, o, 5) end)
  hot(k .. " count", function ()
    return runs(function () local s = work(o, 300); return s, room(0) end)
  end, 12)
end
