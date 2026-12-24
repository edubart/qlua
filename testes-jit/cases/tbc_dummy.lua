-- tbc_dummy.lua: stack slots carry a hidden 'tbclist.delta' (lobject.h:148-154)
-- in the padding after the tag byte.  Lua stores dummy tbc nodes (delta 0)
-- in ARBITRARY live registers when two tbc variables are > SHRT_MAX slots
-- apart (lfunc.c:179-182).  Any compiled code that copies a TValue as 16
-- bytes (struct copy / movdqu) or writes the tag with a wide store can turn a
-- dummy into a fake tbc entry -> __close called on the wrong value.
local log = {}
local cm = {__close = function(o) log[#log + 1] = o.n end}
local function g(...)
  local b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, b11, b12, b13, b14, b15, b16
  local x <close> = setmetatable({n = "inner"}, cm)
  b1 = x; b2 = x; b3 = x; b4 = x; b5 = x; b6 = x; b7 = x; b8 = x
  b9 = x; b10 = x; b11 = x; b12 = x; b13 = x; b14 = x; b15 = x; b16 = x
  return select("#", ...)
end
local big = {}
for i = 1, 32800 do big[i] = i end
local res = {}
for n = 32720, 32780 do
  log = {}
  local ok, err = pcall(function()
    local o <close> = setmetatable({n = "outer"}, cm)
    return g(table.unpack(big, 1, n))
  end)
  res[#res + 1] = table.concat(log, ",")
  if table.concat(log, ",") ~= "inner,outer" then
    print("tbc_dummy FAIL at n=" .. n .. ": " .. table.concat(log, ",") .. " " .. tostring(err))
    os.exit(1)
  end
end
print("tbc_dummy OK", #res)
