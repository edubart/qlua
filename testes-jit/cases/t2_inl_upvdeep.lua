-- tier 2: an inlined callee that reads, through an open upvalue, a local of
-- the loop's own frame that the region keeps in a register.  The callee is
-- the loop function's child, or nested more than 7 levels deep in it, or in
-- a large tree of Protos (more than 4096).  Every value is printed.
local function deep(n)
  local x = 0
  local get = (function() return (function() return (function() return (function()
    return (function() return (function() return (function() return (function()
      return function(a) return x + a end
    end)() end)() end)() end)() end)() end)() end)() end)()
  local s = 0
  for i = 1, n do
    x = x + 1
    s = s + get(i)
  end
  return s, x
end
for r = 1, 5 do print("deep", r, deep(200)) end

local function plain(n)
  local x = 0
  local get = function(a) return x + a end
  local s = 0
  for i = 1, n do
    x = x + 1
    s = s + get(i)
  end
  return s, x
end
for r = 1, 5 do print("plain", r, plain(200)) end

-- many sibling Protos before the callee
local src = {"local n = ...", "local x = 0", "local dummy = {}"}
for i = 1, 4200 do src[#src + 1] = "dummy[" .. i .. "] = function() return " .. i .. " end" end
src[#src + 1] = "local get = function(a) return x + a end"
src[#src + 1] = "local s = 0"
src[#src + 1] = "for i = 1, n do x = x + 1; s = s + get(i) end"
src[#src + 1] = "return s, x"
local wide = assert(load(table.concat(src, "\n")))
for r = 1, 5 do print("wide", r, wide(200)) end
