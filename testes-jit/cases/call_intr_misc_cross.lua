-- type / select intrinsic sites (CALL__itype, CALL__isel, CALL__isel0)
-- crossed with the call protocol, '#' and appends: compiled Lua callees
-- named 'type'/'select' that return through POST to an intrinsic site
-- (deep, with live registers above and below, yielding, raising),
-- intrinsic sites in generic-for bodies that append and take '#', long
-- '#' strings, and select over a stack just grown by table.unpack.
-- Every result is printed.
local case = dofile((arg and arg[0] or ""):match("^(.-)[^/]*$") .. "_harness.lua")

case("lua-callee-named-type", function (it)
  local out = {}
  local realtype = type
  local function type (x, d)   -- compiled Lua callee at a 'type' site
    if d and d > 0 then
      local a, b, c = d, d * 2, d * 3
      local r = type(x, d - 1)  -- recursion through the same site kind
      return r .. ":" .. (a + b + c)
    end
    return "L" .. realtype(x)  -- the real 'type' inside the callee
  end
  for i = 1, 8 do
    local before, x = i * 7, (i % 2 == 0) and {} or i
    local r = type(x, i % 4)
    local after = before + 1
    out[#out + 1] = r .. "|" .. before .. "|" .. after
  end
  return table.concat(out, ",")
end)

case("lua-callee-named-select", function (it)
  local out = {}
  local realselect = select
  local function select (n, ...)
    if n == "#" then return 100 + realselect("#", ...) end
    local v = (realselect(n, ...))
    return v, "extra"   -- two results, one wanted
  end
  for i = 1, 6 do
    local k = i
    local r = select(i % 3 + 1, "a", "b", "c", "d")
    local h = select("#", 1, nil, i)
    out[#out + 1] = tostring(r) .. ":" .. h .. ":" .. k
  end
  local function va (...) return (select(...)) end
  out[#out + 1] = tostring(va(2, "x", "y"))
  return table.concat(out, ",")
end)

case("lua-callee-yield-and-error", function (it)
  local out = {}
  local function type (x) coroutine.yield(x); return "Y" end
  local co = coroutine.wrap(function ()
    local s = 0
    for i = 1, 3 do local r = type(i); s = s + #r end
    return "done" .. s
  end)
  for i = 1, 4 do out[#out + 1] = tostring(co()) end
  local function select (n) error("sel" .. tostring(n)) end
  local ok, e = pcall(function () local r = select(3); return r end)
  out[#out + 1] = tostring(ok) .. ":" .. tostring(e):gsub("^.-:%d+: ", "")
  return table.concat(out, ",")
end)

case("forin-appends", function (it)
  local src = {10, "s", true, {}, 2.5, n = 1, m = "x"}
  local out, tys = {}, {}
  for k, v in pairs({a = 1}) do out[#out + 1] = type(k) .. type(v) end
  for i, v in ipairs(src) do
    tys[#tys + 1] = type(v)
    tys[#tys + 1] = select("#", i, v, nil)
    local l = (select(-1, i, v))
    tys[#tys + 1] = (type(l) == "table") and "tbl" or l
  end
  out[#out + 1] = #tys
  for i = 1, #tys do out[#out + 1] = tostring(tys[i]) end
  local function gen (...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = (select(i, ...)) end return t end
  local g = gen(1, nil, 3, nil)
  out[#out + 1] = #g .. ":" .. tostring(g[1]) .. tostring(g[3])
  return table.concat(out, ",")
end)

case("long-hash-and-big-stack", function (it)
  local out = {}
  local long = "#" .. string.rep("z", 60)
  out[#out + 1] = select(long, 1, 2, 3)
  out[#out + 1] = tostring(pcall(select, string.rep("y", 60), 1))
  local big = {}
  for i = 1, 300 do big[i] = i end
  for _, n in ipairs({1, 150, 299, 300, 301, -1, -300}) do
    out[#out + 1] = tostring((select(n, table.unpack(big))))
  end
  out[#out + 1] = select("#", table.unpack(big))
  return table.concat(out, ",")
end)
