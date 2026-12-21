-- tier 2 (t2inl): the upvalue alias check of an inlined callee.  A callee
-- reading, through an open upvalue, a local of the loop's own frame that
-- the region keeps in a register must not be inlined.  The search for the
-- chain of upvalue descriptors from the caller's Proto down to the callee
-- gives up on deep nesting (more than 7 levels) and on large Proto trees
-- (more than 4096 nested Protos); giving up must mean "may alias", not
-- "not nested".  Also the plain case (point t2.inl.upv).  Every value is
-- printed; run by diff.sh and stockdiff.sh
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
