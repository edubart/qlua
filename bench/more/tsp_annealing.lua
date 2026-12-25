--@ numeric small=500
-- Travelling salesman by simulated annealing: cities on a plane, a full
-- distance matrix, segment reversals and city moves proposed at random,
-- then plain 2-opt until no exchange helps. N is the number of proposals
-- per temperature.

local proposals = tonumber(arg and arg[1]) or 50000
local CITIES = 120

local Random = {}
Random.__index = Random

function Random.new(seed)
  return setmetatable({ state = seed }, Random)
end

function Random:real()
  self.state = self.state * 48271 % 2147483647
  return self.state / 2147483647
end

function Random:int(low, high)
  return low + math.floor(self:real() * (high - low + 1))
end

local rng = Random.new(777)

local function make_distances(n)
  local xs, ys = {}, {}
  for i = 1, n do
    xs[i], ys[i] = rng:real() * 1000, rng:real() * 1000
  end
  local dist = {}
  for i = 1, n do
    dist[i] = {}
    for j = 1, n do
      local dx, dy = xs[i] - xs[j], ys[i] - ys[j]
      dist[i][j] = math.sqrt(dx * dx + dy * dy)
    end
  end
  return dist
end

local function tour_length(tour, dist)
  local sum = dist[tour[#tour]][tour[1]]
  for i = 2, #tour do sum = sum + dist[tour[i - 1]][tour[i]] end
  return sum
end

local function reverse(tour, i, j)
  while i < j do
    tour[i], tour[j] = tour[j], tour[i]
    i, j = i + 1, j - 1
  end
end

-- change in length when tour[i..j] is reversed
local function reversal_delta(tour, dist, i, j)
  local n = #tour
  local before = tour[i == 1 and n or i - 1]
  local after = tour[j == n and 1 or j + 1]
  local a, b = tour[i], tour[j]
  return dist[before][b] + dist[a][after] - dist[before][a] - dist[b][after]
end

local function anneal(tour, dist)
  local n = #tour
  local length = tour_length(tour, dist)
  local temperature, accepted = 200, 0
  while temperature > 1 do
    for _ = 1, proposals do
      local i, j = rng:int(1, n), rng:int(1, n)
      if i > j then i, j = j, i end
      if i < j and j - i < n - 2 then
        if rng:real() < 0.7 then
          local delta = reversal_delta(tour, dist, i, j)
          if delta < 0 or rng:real() < math.exp(-delta / temperature) then
            reverse(tour, i, j)
            length = length + delta
            accepted = accepted + 1
          end
        elseif i > 1 and j < n then
          -- move the city at i to just behind the one at j
          local city = tour[i]
          local delta = dist[tour[i - 1]][tour[i + 1]] + dist[tour[j]][city] + dist[city][tour[j + 1]]
            - dist[tour[i - 1]][city] - dist[city][tour[i + 1]] - dist[tour[j]][tour[j + 1]]
          if delta < 0 or rng:real() < math.exp(-delta / temperature) then
            for k = i, j - 1 do tour[k] = tour[k + 1] end
            tour[j] = city
            length = length + delta
            accepted = accepted + 1
          end
        end
      end
    end
    temperature = temperature * 0.8
  end
  return length, accepted
end

local function two_opt(tour, dist)
  local n, rounds = #tour, 0
  repeat
    local improved = false
    for i = 1, n - 1 do
      for j = i + 1, n do
        if j - i < n - 2 and reversal_delta(tour, dist, i, j) < -1e-9 then
          reverse(tour, i, j)
          improved = true
        end
      end
    end
    rounds = rounds + 1
  until not improved
  return rounds
end

local dist = make_distances(CITIES)
local tour = {}
for i = 1, CITIES do tour[i] = i end
local initial = tour_length(tour, dist)
local length, accepted = anneal(tour, dist)
if math.abs(length - tour_length(tour, dist)) > 1e-5 then error("lost track of the length") end
local rounds = two_opt(tour, dist)

local seen, checksum = {}, 0
for i, city in ipairs(tour) do
  if seen[city] then error("city visited twice") end
  seen[city] = true
  checksum = (checksum + i * city) % 1000003
end
local final = tour_length(tour, dist)
if #tour ~= CITIES or final > length + 1e-5 then error("bad tour") end

print(string.format("%d cities: %.4f at first, %.4f annealed, %.4f after %d rounds of 2-opt",
  CITIES, initial, length, final, rounds))
print(string.format("%d moves accepted, checksum %d", accepted, checksum))
