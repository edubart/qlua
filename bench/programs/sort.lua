--@ other small=1500
-- Sorting: heapsort of numbers, quicksort of records with a comparator, both
-- in Lua, and 'table.sort' with the same comparator, which C calls.

local N = tonumber(arg and arg[1]) or 250000   -- numbers to sort

local seed = 42
local function lcg()
  seed = (seed * 16807) % 2147483647
  return seed
end

-- Classic in-place heapsort (1-based array).
local function heapsort(a, n)
  local function sift(start, stop)
    local root = start
    local value = a[root]
    while true do
      local child = root * 2
      if child > stop then break end
      if child < stop and a[child] < a[child + 1] then
        child = child + 1
      end
      if value < a[child] then
        a[root] = a[child]
        root = child
      else
        break
      end
    end
    a[root] = value
  end

  for start = math.floor(n / 2), 1, -1 do
    sift(start, n)
  end
  for stop = n, 2, -1 do
    a[1], a[stop] = a[stop], a[1]
    sift(1, stop - 1)
  end
end

-- Recursive quicksort (median-of-three, insertion sort for small ranges).
local function quicksort(a, lo, hi, less)
  while hi - lo > 16 do
    local mid = math.floor((lo + hi) / 2)
    if less(a[mid], a[lo]) then a[mid], a[lo] = a[lo], a[mid] end
    if less(a[hi], a[lo]) then a[hi], a[lo] = a[lo], a[hi] end
    if less(a[hi], a[mid]) then a[hi], a[mid] = a[mid], a[hi] end
    local pivot = a[mid]
    local i, j = lo, hi
    while i <= j do
      while less(a[i], pivot) do i = i + 1 end
      while less(pivot, a[j]) do j = j - 1 end
      if i <= j then
        a[i], a[j] = a[j], a[i]
        i = i + 1
        j = j - 1
      end
    end
    -- Recurse into the smaller half, loop on the larger one.
    if j - lo < hi - i then
      quicksort(a, lo, j, less)
      lo = i
    else
      quicksort(a, i, hi, less)
      hi = j
    end
  end
  for i = lo + 1, hi do
    local v = a[i]
    local j = i - 1
    while j >= lo and less(v, a[j]) do
      a[j + 1] = a[j]
      j = j - 1
    end
    a[j + 1] = v
  end
end

local function check_sorted(a, n, less)
  for i = 1, n - 1 do
    if less(a[i + 1], a[i]) then
      error("array not sorted at " .. string.format("%d", i))
    end
  end
end

local SIZE = N
local checksum = 0

for iter = 1, 3 do
  -- Heapsort of plain integers.
  local a = {}
  for i = 1, SIZE do a[i] = lcg() % 1000000 end
  heapsort(a, SIZE)
  check_sorted(a, SIZE, function(x, y) return x < y end)
  checksum = (checksum + a[1] + a[SIZE] + a[math.floor(SIZE / 2) + iter]) % 1000000007

  -- Quicksort of records, descending by key then ascending by id.
  local recs = {}
  local recs2 = {}
  for i = 1, SIZE / 4 do
    recs[i] = { key = lcg() % 1000, id = i }
    recs2[i] = recs[i]
  end
  local function desc(r1, r2)
    if r1.key ~= r2.key then return r1.key > r2.key end
    return r1.id < r2.id
  end
  local n = #recs
  quicksort(recs, 1, n, desc)
  table.sort(recs2, desc)
  for i = 1, n do
    if recs2[i] ~= recs[i] then error("the two sorts differ") end
  end
  check_sorted(recs, n, desc)
  checksum = (checksum + recs[1].key * 7 + recs[n].id + recs[iter].id) % 1000000007
end

print(string.format("sort %d", checksum))
