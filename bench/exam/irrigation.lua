--@ numeric small=7
-- Daily soil water balance of a farm: several fields, layered soils, three crops,
-- and an irrigation rule that has to share one pump between the fields.

local seasons = tonumber(arg and arg[1]) or 340

local seed = 4711
local function rnd()
  seed = (seed * 16807) % 2147483647
  return seed / 2147483647
end

local crops = {
  maize   = { sow = 110, stages = {25, 40, 45, 30}, kc = {0.30, 1.20, 0.55}, root = 1.2, p = 0.55, ky = 1.25, ymax = 12.5 },
  potato  = { sow = 100, stages = {25, 30, 45, 30}, kc = {0.50, 1.15, 0.75}, root = 0.6, p = 0.35, ky = 1.10, ymax = 48.0 },
  soybean = { sow = 125, stages = {20, 30, 60, 25}, kc = {0.40, 1.15, 0.50}, root = 0.9, p = 0.50, ky = 0.85, ymax = 3.9 },
}

local soils = {
  sand = { fc = 0.12, wp = 0.05, sat = 0.38, drain = 0.8 },
  loam = { fc = 0.27, wp = 0.12, sat = 0.46, drain = 0.5 },
  clay = { fc = 0.39, wp = 0.23, sat = 0.52, drain = 0.2 },
}

local LAYERS = 6
local THICK = 0.2 -- m

local function newField(name, soil, crop, area)
  local f = { name = name, soil = soils[soil], crop = crops[crop], cropName = crop, area = area,
              water = {}, irrigation = 0, drainage = 0, runoff = 0, eta = 0, etc = 0, yields = 0 }
  for i = 1, LAYERS do
    f.water[i] = f.soil.fc * THICK * 1000 -- mm
  end
  return f
end

-- crop coefficient, linear between the stages
local function cropCoefficient(crop, das)
  local s, kc = crop.stages, crop.kc
  if das < 0 then return 0.15, 0 end
  if das < s[1] then return kc[1], das / (s[1] + s[2]) end
  das = das - s[1]
  if das < s[2] then
    return kc[1] + (kc[2] - kc[1]) * das / s[2], (das + s[1]) / (s[1] + s[2])
  end
  das = das - s[2]
  if das < s[3] then return kc[2], 1 end
  das = das - s[3]
  if das < s[4] then return kc[2] + (kc[3] - kc[2]) * das / s[4], 1 end
  return 0.15, 0
end

-- Hargreaves reference evapotranspiration, mm per day
local function referenceET(day, tmin, tmax, lat)
  local dr = 1 + 0.033 * math.cos(2 * math.pi * day / 365)
  local decl = 0.409 * math.sin(2 * math.pi * day / 365 - 1.39)
  local ws = math.acos(-math.tan(lat) * math.tan(decl))
  local ra = 24 * 60 / math.pi * 0.0820 * dr *
    (ws * math.sin(lat) * math.sin(decl) + math.cos(lat) * math.cos(decl) * math.sin(ws))
  return 0.0023 * (ra * 0.408) * ((tmin + tmax) / 2 + 17.8) * math.sqrt(tmax - tmin)
end

local function weather(day, wet)
  local mean = 11 - 10 * math.cos(2 * math.pi * (day - 20) / 365) + (rnd() - 0.5) * 6
  local range = 6 + rnd() * 8
  local rain = 0
  if rnd() < (wet and 0.55 or 0.2) then rain = -7 * math.log(1 - rnd() * 0.999) end
  return { tmin = mean - range / 2, tmax = mean + range / 2, rain = rain }
end

local function infiltrate(f, amount)
  local soil = f.soil
  local satmm = soil.sat * THICK * 1000
  local fcmm = soil.fc * THICK * 1000
  local limit = 60 * soil.drain
  if amount > limit then
    f.runoff = f.runoff + amount - limit
    amount = limit
  end
  for i = 1, LAYERS do
    local w = f.water[i] + amount
    amount = 0
    if w > satmm then
      amount = w - satmm
      w = satmm
    end
    if w > fcmm then
      local d = (w - fcmm) * soil.drain
      amount = amount + d
      w = w - d
    end
    f.water[i] = w
  end
  f.drainage = f.drainage + amount
end

-- take water up from the root zone, returns actual uptake
local function transpire(f, demand, depth)
  local taw, avail = 0, 0
  local nl = math.max(1, math.min(LAYERS, math.ceil(depth / THICK)))
  local wp = f.soil.wp * THICK * 1000
  for i = 1, nl do
    taw = taw + (f.soil.fc - f.soil.wp) * THICK * 1000
    avail = avail + math.max(0, f.water[i] - wp)
  end
  local raw = f.crop.p * taw
  local depletion = taw - avail
  local ks = 1
  if depletion > raw then ks = math.max(0, (taw - depletion) / (taw - raw)) end
  local want, got = demand * ks, 0
  for i = 1, nl do
    local share = want * (f.water[i] - wp) / math.max(avail, 1e-9)
    if share > 0 then
      share = math.min(share, f.water[i] - wp)
      f.water[i] = f.water[i] - share
      got = got + share
    end
  end
  return got, depletion / taw
end

local function season(fields, pump)
  for _, f in ipairs(fields) do f.eta, f.etc = 0, 0 end
  local wet = false
  local requests = {}
  for day = 90, 280 do
    local w = weather(day, wet)
    wet = w.rain > 0
    local et0 = referenceET(day, w.tmin, w.tmax, 0.79)
    for i = #requests, 1, -1 do requests[i] = nil end
    for _, f in ipairs(fields) do
      local kc, growth = cropCoefficient(f.crop, day - f.crop.sow)
      infiltrate(f, w.rain)
      local depth = 0.15 + (f.crop.root - 0.15) * growth
      local got, dry = transpire(f, et0 * kc, depth)
      if growth > 0 then
        f.eta = f.eta + got
        f.etc = f.etc + et0 * kc
        if dry > f.crop.p * 0.9 then requests[#requests + 1] = { field = f, dry = dry } end
      end
    end
    table.sort(requests, function(a, b)
      if a.dry ~= b.dry then return a.dry > b.dry end
      return a.field.name < b.field.name
    end)
    local left = pump
    for _, r in ipairs(requests) do
      local mm = math.min(25, left / (10 * r.field.area))
      if mm < 5 then break end
      left = left - mm * 10 * r.field.area
      infiltrate(r.field, mm)
      r.field.irrigation = r.field.irrigation + mm
    end
  end
  for _, f in ipairs(fields) do
    local c = f.crop
    f.yields = f.yields + math.max(0, c.ymax * (1 - c.ky * (1 - f.eta / f.etc)))
  end
end

local fields = {
  newField("north", "loam", "maize", 8), newField("river", "clay", "soybean", 12),
  newField("hill", "sand", "potato", 4), newField("church", "loam", "potato", 5),
  newField("long", "sand", "maize", 9), newField("mill", "clay", "maize", 6),
}
for _ = 1, seasons do season(fields, 2400) end

local sum = 0
for _, f in ipairs(fields) do
  print(string.format("%-7s %-8s irrigation %7.2f mm  drainage %7.2f mm  yield %6.3f t/ha",
    f.name, f.cropName, f.irrigation / seasons, f.drainage / seasons, f.yields / seasons))
  sum = sum + f.irrigation + f.drainage * 3 + f.runoff * 5 + f.yields * 7
end
print(string.format("checksum %.6f", sum))
