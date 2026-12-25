--@ numeric small=2
-- Gradient boosting of small regression trees on made-up house sales, with a
-- held-out set to report the error as trees are added.

local TREES = tonumber(arg and arg[1]) or 115
local ROWS, DEPTH, SHRINK, MIN_LEAF = 700, 3, 0.2, 12

local state = 99991
local function uniform()
  state = (state * 16807) % 2147483647
  return state / 2147483647
end
local function gaussian()
  local s = 0
  for _ = 1, 12 do s = s + uniform() end
  return s - 6
end

local features = { "surface", "rooms", "age", "distance", "floor", "energy" }

local function makeHouse()
  local h = {}
  h.surface = 30 + 170 * uniform()
  h.rooms = 1 + math.floor(h.surface / 28 + uniform() * 2)
  h.age = math.floor(100 * uniform())
  h.distance = 25 * uniform() * uniform()
  h.floor = math.floor(uniform() * 9)
  h.energy = 1 + math.floor(uniform() * 7)
  local price = 40 + 3.1 * h.surface + 9 * h.rooms - 6 * h.distance
  if h.age < 10 then price = price * 1.15 elseif h.age > 70 then price = price * 1.05 end
  if h.energy >= 6 then price = price * 0.88 end
  if h.floor > 4 and h.distance < 5 then price = price + 35 end
  h.price = price + 12 * gaussian()
  return h
end

local function mean(rows, field)
  local s = 0
  for _, r in ipairs(rows) do s = s + r[field] end
  return s / #rows
end

local function bestSplit(rows)
  local best
  local total = 0
  for _, r in ipairs(rows) do total = total + r.residual end
  local n = #rows
  local base = total * total / n
  for _, f in ipairs(features) do
    table.sort(rows, function(a, b)
      if a[f] ~= b[f] then return a[f] < b[f] end
      return a.id < b.id
    end)
    local left = 0
    for i = 1, n - MIN_LEAF do
      left = left + rows[i].residual
      if i >= MIN_LEAF and rows[i][f] < rows[i + 1][f] then
        local right = total - left
        local gain = left * left / i + right * right / (n - i) - base
        if not best or gain > best.gain then
          best = { gain = gain, feature = f, at = (rows[i][f] + rows[i + 1][f]) / 2 }
        end
      end
    end
  end
  return best
end

local importance = {}
for _, f in ipairs(features) do importance[f] = 0 end

local function grow(rows, depth)
  local split = depth > 0 and #rows >= 2 * MIN_LEAF and bestSplit(rows)
  if not split or split.gain < 1e-6 then
    return { value = mean(rows, "residual") * SHRINK }
  end
  importance[split.feature] = importance[split.feature] + split.gain
  local lo, hi = {}, {}
  for _, r in ipairs(rows) do
    if r[split.feature] < split.at then lo[#lo + 1] = r else hi[#hi + 1] = r end
  end
  return { feature = split.feature, at = split.at, lo = grow(lo, depth - 1), hi = grow(hi, depth - 1) }
end

local function predict(tree, row)
  while tree.feature do
    if row[tree.feature] < tree.at then tree = tree.lo else tree = tree.hi end
  end
  return tree.value
end

local function rmse(rows)
  local s = 0
  for _, r in ipairs(rows) do s = s + (r.price - r.guess) ^ 2 end
  return math.sqrt(s / #rows)
end

local train, test = {}, {}
for i = 1, ROWS do
  local h = makeHouse()
  h.id = i
  local set = i % 4 == 0 and test or train
  set[#set + 1] = h
end

local start = mean(train, "price")
for _, set in ipairs({ train, test }) do
  for _, r in ipairs(set) do r.guess = start end
end
local before = rmse(test)
local forest = {}
for t = 1, TREES do
  local work = {}
  for _, r in ipairs(train) do
    r.residual = r.price - r.guess
    if uniform() < 0.8 then work[#work + 1] = r end
  end
  local tree = grow(work, DEPTH)
  forest[t] = tree
  for _, r in ipairs(train) do r.guess = r.guess + predict(tree, r) end
  for _, r in ipairs(test) do r.guess = r.guess + predict(tree, r) end
end

table.sort(features, function(a, b) return importance[a] > importance[b] end)
print(string.format("rows %d/%d trees %d", #train, #test, #forest))
print(string.format("rmse before %.5f train %.5f test %.5f", before, rmse(train), rmse(test)))
print(string.format("top features %s, %s, %s", features[1], features[2], features[3]))
local check = 0
for _, r in ipairs(test) do check = check + r.guess end
print(string.format("checksum %.6f", check))
