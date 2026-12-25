--@ numeric small=110
-- Statistics for a two-arm trial: descriptive figures, rank test, bootstrap
-- interval of the difference in medians and a covariate-adjusted regression.

local RESAMPLES = tonumber(arg and arg[1]) or 6000

local function newRandom(seed)
  local state = seed
  local rng = {}
  function rng.uniform()
    state = (state * 48271) % 2147483647
    return state / 2147483647
  end
  function rng.int(n) return math.floor(rng.uniform() * n) + 1 end
  function rng.normal(mu, sigma)
    local u, v = rng.uniform(), rng.uniform()
    return mu + sigma * math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v)
  end
  return rng
end

local rng = newRandom(31337)

local function recruit(n)
  local patients = {}
  for i = 1, n do
    local p = { id = i, arm = i % 2 == 0 and "drug" or "placebo" }
    p.age = math.floor(rng.normal(55, 11) + 0.5)
    p.weight = rng.normal(78, 13)
    p.baseline = rng.normal(150, 14)
    local effect = p.arm == "drug" and -9 or -2
    p.after = p.baseline + effect + 0.12 * (p.age - 55) + rng.normal(0, 8)
    p.change = p.after - p.baseline
    patients[i] = p
  end
  return patients
end

local function pluck(rows, field, arm)
  local out = {}
  for _, r in ipairs(rows) do
    if arm == nil or r.arm == arm then out[#out + 1] = r[field] end
  end
  return out
end

local function quantile(sorted, q)
  local h = (#sorted - 1) * q + 1
  local lo = math.floor(h)
  local hi = math.min(lo + 1, #sorted)
  return sorted[lo] + (h - lo) * (sorted[hi] - sorted[lo])
end

local function describe(values)
  local n, mean, m2, m3 = 0, 0, 0, 0
  for _, x in ipairs(values) do
    n = n + 1
    local d = x - mean
    local dn = d / n
    local t = d * dn * (n - 1)
    mean = mean + dn
    m3 = m3 + t * dn * (n - 2) - 3 * dn * m2
    m2 = m2 + t
  end
  return { n = n, mean = mean, sd = math.sqrt(m2 / (n - 1)), skew = math.sqrt(n) * m3 / m2 ^ 1.5 }
end

local function rankTest(a, b)
  local all = {}
  for _, v in ipairs(a) do all[#all + 1] = { v = v, first = true } end
  for _, v in ipairs(b) do all[#all + 1] = { v = v, first = false } end
  table.sort(all, function(x, y) return x.v < y.v end)
  local sum, i = 0, 1
  while i <= #all do
    local j = i
    while j < #all and all[j + 1].v == all[i].v do j = j + 1 end
    for k = i, j do
      if all[k].first then sum = sum + (i + j) / 2 end
    end
    i = j + 1
  end
  local na, nb = #a, #b
  local u = sum - na * (na + 1) / 2
  return u, (u - na * nb / 2) / math.sqrt(na * nb * (na + nb + 1) / 12)
end

local function resampleMedian(values)
  local copy = {}
  for i = 1, #values do copy[i] = values[rng.int(#values)] end
  table.sort(copy)
  return quantile(copy, 0.5)
end

local function bootstrap(a, b, times)
  local diffs = {}
  for t = 1, times do diffs[t] = resampleMedian(a) - resampleMedian(b) end
  table.sort(diffs)
  return quantile(diffs, 0.025), quantile(diffs, 0.975)
end

-- ordinary least squares through the normal equations
local function regress(rows, response, terms)
  local p = #terms
  local m = {}
  for i = 1, p do
    m[i] = {}
    for j = 1, p + 1 do m[i][j] = 0 end
  end
  for _, row in ipairs(rows) do
    local x = {}
    for i, f in ipairs(terms) do x[i] = f(row) end
    for i = 1, p do
      for j = 1, p do m[i][j] = m[i][j] + x[i] * x[j] end
      m[i][p + 1] = m[i][p + 1] + x[i] * row[response]
    end
  end
  for c = 1, p do
    local pivot = c
    for r = c + 1, p do
      if math.abs(m[r][c]) > math.abs(m[pivot][c]) then pivot = r end
    end
    m[c], m[pivot] = m[pivot], m[c]
    for r = 1, p do
      if r ~= c then
        local k = m[r][c] / m[c][c]
        for j = c, p + 1 do m[r][j] = m[r][j] - k * m[c][j] end
      end
    end
  end
  local beta = {}
  for i = 1, p do beta[i] = m[i][p + 1] / m[i][i] end
  return beta
end

local patients = recruit(400)
local drug, placebo = pluck(patients, "change", "drug"), pluck(patients, "change", "placebo")
for _, arm in ipairs({ "drug", "placebo" }) do
  local d = describe(pluck(patients, "change", arm))
  print(string.format("%-8s n=%d mean=%.4f sd=%.4f skew=%.4f", arm, d.n, d.mean, d.sd, d.skew))
end
local u, z = rankTest(drug, placebo)
local lo, hi = bootstrap(drug, placebo, RESAMPLES)
print(string.format("U=%.1f z=%.4f median difference [%.4f, %.4f]", u, z, lo, hi))
local beta = regress(patients, "after", {
  function() return 1 end,
  function(p) return p.arm == "drug" and 1 or 0 end,
  function(p) return p.baseline end,
  function(p) return p.age end,
})
print(string.format("regression %.5f %.5f %.5f %.5f", beta[1], beta[2], beta[3], beta[4]))
