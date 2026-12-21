-- weak tables, ephemerons, finalizers, resurrection, coroutines with
-- live (compiled) frames, under incremental and generational modes
local function run(mode)
  collectgarbage(mode)
  local out = {}
  local function log(...)
    local a = table.pack(...)
    for i = 1, a.n do a[i] = tostring(a[i]) end
    out[#out + 1] = table.concat(a, " ", 1, a.n)
  end
  -- weak values / keys / ephemerons
  local wk = setmetatable({}, {__mode = "k"})
  local wv = setmetatable({}, {__mode = "v"})
  local wkv = setmetatable({}, {__mode = "kv"})
  local keep = {}
  for i = 1, 200 do
    local k, v = {i}, {i * 2}
    wk[k] = v; wv[i] = v; wkv[k] = v
    if i % 3 == 0 then keep[#keep + 1] = k end
    if i % 5 == 0 then keep[#keep + 1] = v end
  end
  -- ephemeron chain: value refers to the next key
  local eph = setmetatable({}, {__mode = "k"})
  local first = {}
  local k = first
  for i = 1, 50 do local nk = {}; eph[k] = nk; k = nk end
  collectgarbage(); collectgarbage()
  local n1, n2, n3, n4 = 0, 0, 0, 0
  for _ in pairs(wk) do n1 = n1 + 1 end
  for _ in pairs(wv) do n2 = n2 + 1 end
  for _ in pairs(wkv) do n3 = n3 + 1 end
  for _ in pairs(eph) do n4 = n4 + 1 end
  log("weak", n1, n2, n3, n4)
  first = nil; collectgarbage(); collectgarbage()
  n4 = 0 for _ in pairs(eph) do n4 = n4 + 1 end
  log("eph after", n4)
  -- weak table with string and number keys (never collected)
  local ws = setmetatable({}, {__mode = "k"})
  for i = 1, 20 do ws["s" .. i] = {}; ws[i] = {}; ws[i + 0.5] = true end
  collectgarbage()
  local ns = 0 for _ in pairs(ws) do ns = ns + 1 end
  log("weak strkeys", ns)
  -- finalizers: order, resurrection, re-registration
  local order = {}
  local resurrected
  for i = 1, 10 do
    setmetatable({i}, {__gc = function(o)
      order[#order + 1] = o[1]
      if o[1] == 5 then resurrected = o end
    end})
  end
  collectgarbage(); collectgarbage()
  log("fin order", table.concat(order, ","))
  log("resurrected", resurrected and resurrected[1])
  resurrected = nil; collectgarbage(); collectgarbage()
  log("fin count", #order)
  -- finalizer that allocates heavily and builds tables while GC runs
  local built = {}
  for i = 1, 30 do
    setmetatable({}, {__gc = function()
      local t = {} for j = 1, 100 do t[j] = {j} end
      built[#built + 1] = #t
    end})
  end
  for i = 1, 2000 do local x = {i, tostring(i)} end
  collectgarbage(); collectgarbage()
  log("fin alloc", #built)
  -- weak value table in a hot loop (compiled code reading collected entries)
  local cache = setmetatable({}, {__mode = "v"})
  local hits = 0
  local function get(i)
    local v = cache[i]
    if v == nil then v = {i}; cache[i] = v else hits = hits + 1 end
    return v[1]
  end
  local s = 0
  for r = 1, 5 do
    for i = 1, 100 do s = s + get(i) end
    collectgarbage()
  end
  log("cache", s)
  -- coroutines suspended in hot frames, then dropped and collected
  local alive = 0
  for c = 1, 50 do
    local co = coroutine.wrap(function(a)
      local acc = 0
      for i = 1, 1000 do
        acc = acc + i * a
        if i % 100 == 0 then a = coroutine.yield(acc) or a end
      end
      return acc
    end)
    local r = co(c); r = co(c + 1)
    alive = alive + r % 7
  end
  collectgarbage(); collectgarbage()
  log("coros", alive)
  -- coroutine with pending to-be-closed variable collected (never closed)
  local closed = 0
  for c = 1, 10 do
    local co = coroutine.create(function()
      local x <close> = setmetatable({}, {__close = function() closed = closed + 1 end})
      coroutine.yield(1)
    end)
    coroutine.resume(co)
    if c % 2 == 0 then coroutine.close(co) end
  end
  collectgarbage(); collectgarbage()
  log("tbc", closed)
  -- table growth with nil stores and border changes during GC steps
  local t = {}
  for i = 1, 3000 do
    t[i] = i
    if i % 7 == 0 then t[i - 3] = nil end
    if i % 500 == 0 then collectgarbage("step", 0) end
  end
  local cnt = 0 for _ in pairs(t) do cnt = cnt + 1 end
  log("grow", cnt, t[3000], t[2997], rawlen(t) >= 0)
  print(mode, table.concat(out, " | "))
end
run("incremental")
run("generational")
run("incremental")
