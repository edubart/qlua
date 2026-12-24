-- self-recursion vs stock: stack overflow inside recursion, an
-- error handler that inspects every level (getinfo, getlocal), runs the
-- GC and builds the traceback; repeated to shrink and regrow the stack
local function down(n, m)
  if n == 0 then return m end
  local x = down(n + 1, m - 1)   -- never reaches 0: overflows
  return x + 1
end
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function inspect(msg)
  collectgarbage()
  local out = {tostring(msg)}
  local lv = 1
  while true do
    local ar = debug.getinfo(lv, "nSltur")
    if not ar then break end
    if lv > 40 then break end
    do
      local locs = {}
      local i = 1
      while true do
        local name, v = debug.getlocal(lv, i)
        if not name then break end
        locs[#locs + 1] = name .. "=" .. tostring(v)
        i = i + 1
      end
      out[#out + 1] = string.format("%d %s %s %s %d %s %s %d %d [%s]", lv, tostring(ar.name),
        tostring(ar.namewhat), ar.short_src, ar.currentline, tostring(ar.istailcall),
        ar.what, ar.nparams, ar.ftransfer or -1, table.concat(locs, ","))
    end
    lv = lv + 1
  end
  local lo, hi = 40, 1 << 20  -- number of levels (binary search)
  while lo < hi do local mid = (lo + hi + 1) // 2
    if debug.getinfo(mid, "l") then lo = mid else hi = mid - 1 end end
  out[#out + 1] = "levels " .. lo
  for _, d in ipairs{lo - 3, lo - 2, lo - 1, lo, lo // 2} do
    local ar = debug.getinfo(d, "nSl")
    local name, v = debug.getlocal(d, 1)
    local name2, v2 = debug.getlocal(d, 2)
    local name3, v3 = debug.getlocal(d, 3)
    out[#out + 1] = string.format("%d %s %d %s %s %s %s %s %s", d, tostring(ar.name), ar.currentline,
      tostring(name), tostring(v), tostring(name2), tostring(v2), tostring(name3), tostring(v3))
  end
  collectgarbage()
  out[#out + 1] = debug.traceback("tb", 1)
  return (table.concat(out, "\n"):gsub("%f[%w]0[x0]%x%x%x%x+", "ADDR"))
end
for r = 1, 1 do
  local ok, m = xpcall(down, inspect, 1, r)
  print(ok, m)
  print(fib(r % 20))
end
-- pcall recovery (no handler), repeated
for r = 1, 8 do
  local ok, m = pcall(down, 1, r)
  assert(not ok)
  if r % 4 == 0 then print(m, fib(15)) end
end
-- inside a coroutine
for r = 1, 1 do
  local co = coroutine.create(function(a) local v = fib(a) coroutine.yield(v) return down(1, a) end)
  print(coroutine.resume(co, 20))
  local ok, m = coroutine.resume(co)
  print(ok, m)
  print(#debug.traceback(co), coroutine.status(co))
end
