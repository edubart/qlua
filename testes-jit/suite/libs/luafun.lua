-- Lua Fun: iterators and closures.  Its tests are pieces of code with the
-- output they should have.
package.path = "../_vendor/luafun/?.lua;" .. package.path
require "fun" ()
function dump(gen, init, state) each(print, gen, init, state) end
function dump_state(gen, init, state) for s in gen, init, state do print(s) end end
local out, real = {}, print
local function show(x)
  if type(x) == "number" then return x == math.floor(x) and ("%.0f"):format(x) or ("%.14g"):format(x) end
  return (tostring(x):gsub("0x%x+", "PTR"))
end
for _, name in ipairs{"basic", "compositions", "filtering", "generators", "indexing", "operators", "reducing",
    "slicing", "transformations"} do
  local f = assert(io.open("../_vendor/luafun/" .. name .. ".lua"))
  local src, n = f:read("a"), 0
  f:close()
  for code, want in src:gmatch("(.-)%s*%-%-%[%[test\n(.-)%-%-test%]%]") do
    n = n + 1
    for _ = 1, 3 do
      out = {}
      print = function(...)
        local t = table.pack(...)
        for i = 1, t.n do t[i] = show(t[i]) end
        out[#out + 1] = table.concat(t, " ") .. "\n"
      end
      local g = assert(load(code, "=" .. name .. n))
      local ok, err = pcall(g)
      print = real
      if not ok then out[#out + 1] = "error: " .. err:gsub("^.-:%d+:%s*", "") .. "\n" end
      local got = table.concat(out)
      if got ~= want then real(name, n, code, "got", got) end
    end
  end
  real(name, n)
end
