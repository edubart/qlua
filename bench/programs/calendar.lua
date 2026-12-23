--@ numeric small=40
-- Calendar arithmetic over N years from 2000 on: day numbers and back, days of
-- the week, ISO weeks, Easter, and the holidays that hang on Easter.
-- Checks: every day number goes to a date and back, and dates follow each
-- other; in 400 years there are 688 Fridays the 13th and 71 years of 53 weeks;
-- Easter 2000 is April 23, 2024 March 31, 2038 April 25.

local N = tonumber(arg and arg[1]) or 5300

local function div(a, b)
  return math.floor(a / b)
end

local function is_leap(y)
  return y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)
end

local month_days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function days_in_month(y, m)
  if m == 2 and is_leap(y) then return 29 end
  return month_days[m]
end

-- Julian day number of a Gregorian date
local function to_jdn(y, m, d)
  local a = div(14 - m, 12)
  local yy = y + 4800 - a
  local mm = m + 12 * a - 3
  return d + div(153 * mm + 2, 5) + 365 * yy + div(yy, 4) - div(yy, 100)
    + div(yy, 400) - 32045
end

local function from_jdn(jdn)
  local a = jdn + 32044
  local b = div(4 * a + 3, 146097)
  local c = a - div(146097 * b, 4)
  local d = div(4 * c + 3, 1461)
  local e = c - div(1461 * d, 4)
  local m = div(5 * e + 2, 153)
  return 100 * b + d - 4800 + div(m, 10), m + 3 - 12 * div(m, 10),
    e - div(153 * m + 2, 5) + 1
end

-- 1 = Monday ... 7 = Sunday
local function weekday(jdn)
  return jdn % 7 + 1
end

-- ISO year and week: those of the Thursday in the same week
local function iso_week(jdn)
  local thursday = jdn - weekday(jdn) + 4
  local y = from_jdn(thursday)
  return y, div(thursday - to_jdn(y, 1, 1), 7) + 1
end

-- month and day of Easter Sunday (Meeus, Jones, Butcher)
local function easter(y)
  local a = y % 19
  local b, c = div(y, 100), y % 100
  local d, e = div(b, 4), b % 4
  local g = div(8 * b + 13, 25)
  local h = (19 * a + b - d - g + 15) % 30
  local i, k = div(c, 4), c % 4
  local l = (32 + 2 * e + 2 * i - h - k) % 7
  local m = div(a + 11 * h + 22 * l, 451)
  local month = div(h + l - 7 * m + 114, 31)
  return month, (h + l - 7 * m + 114) % 31 + 1
end

local function check_easter(y, m, d)
  local em, ed = easter(y)
  assert(em == m and ed == d)
end
check_easter(2000, 4, 23)
check_easter(2024, 3, 31)
check_easter(2038, 4, 25)
assert(to_jdn(2000, 1, 1) == 2451545 and weekday(2451545) == 6)

local fridays, long_years = 0, 0
for y = 2000, 2399 do
  for m = 1, 12 do
    if weekday(to_jdn(y, m, 13)) == 5 then fridays = fridays + 1 end
  end
  local _, w = iso_week(to_jdn(y, 12, 28))
  if w == 53 then long_years = long_years + 1 end
end
assert(fridays == 688 and long_years == 71)

-- walk day by day, counting the working days: Monday to Friday, without
-- New Year, May 1, Christmas, Good Friday and Easter Monday
local working, week_sum, latest = 0, 0, 0
local jdn = to_jdn(2000, 1, 1)
for y = 2000, 1999 + N do
  local em, ed = easter(y)
  local sunday = to_jdn(y, em, ed)
  assert(weekday(sunday) == 7)
  latest = math.max(latest, sunday - to_jdn(y, 3, 21))
  for m = 1, 12 do
    for d = 1, days_in_month(y, m) do
      local y2, m2, d2 = from_jdn(jdn)
      assert(y2 == y and m2 == m and d2 == d)
      local wd = weekday(jdn)
      if wd <= 5 then
        local holiday = (m == 1 and d == 1) or (m == 5 and d == 1)
          or (m == 12 and (d == 25 or d == 26))
          or jdn == sunday - 2 or jdn == sunday + 1
        if not holiday then working = working + 1 end
      elseif wd == 7 then
        local _, week = iso_week(jdn)
        week_sum = week_sum + week
      end
      jdn = jdn + 1
    end
  end
end
assert(jdn == to_jdn(2000 + N, 1, 1))

print(string.format("calendar %d days=%d working=%d weeks=%d latest_easter=%d",
  N, jdn - 2451545, working, week_sum, latest))
