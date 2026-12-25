-- An inlined function whose 'return' is not in the region (it gives as many
-- results as come): what its callers still need, as the first argument of
-- 'show', has to be in its slot when the region is left inside of it.
local yield, unpack = coroutine.yield, table.unpack
local function show (...) print(...) end
local function f (n) for i = 1, n do yield(i) end return "end" end
local function run (F, a)
  local co = coroutine.create(F)
  local r = table.pack(coroutine.resume(co, a))
  local n = 0
  while coroutine.status(co) == "suspended" do
    n = n + 1
    r = table.pack(coroutine.resume(co, n % 3 ~= 1))
  end
  return n, unpack(r, 1, r.n)
end
for m = 101, 112 do show(m, run(f, 60 + m)) end

-- 'run' is called for the first time when the loop is about to be compiled:
-- the region leaves at its first global.  (At thresholds 1, 2, 5 and 64)
for _, k in ipairs{0, 3, 9, 127} do
  local function show (...) print(...) end
  local text = [[local show, f, yield, unpack, k = ...
local function run (F, a)
  local co = coroutine.create(F)
  local r = table.pack(coroutine.resume(co, a))
  local n = 0
  while coroutine.status(co) == "suspended" do
    n = n + 1
    r = table.pack(coroutine.resume(co, n % 3 ~= 1))
  end
  return n, unpack(r, 1, r.n)
end
for m = 1, k + 6 do if m > k then show(m, run(f, 162)) end end]]
  load(text)(show, f, yield, unpack, k)
end
