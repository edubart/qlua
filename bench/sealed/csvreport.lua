-- Reads sales records from CSV text (quoted fields, embedded separators),
-- groups them, and prints an aligned table with subtotals.

------------------------------------------------------------------ CSV
-- Iterator over records: each is an array of strings
local function records(text, separator)
  separator = separator or ","
  local pos, length = 1, #text
  local plain = "^([^" .. separator .. "\n]*)([" .. separator .. "\n]?)"
  return function()
    if pos > length then return nil end
    local fields = {}
    while true do
      local value, stop
      if text:sub(pos, pos) == '"' then
        local parts = {}
        repeat
          local close = assert(text:find('"', pos + 1, true), "unterminated field")
          parts[#parts + 1] = text:sub(pos + 1, close - 1)
          pos = close + 1
        until text:sub(pos, pos) ~= '"'
        value = table.concat(parts, '"')
        stop = text:sub(pos, pos)
        pos = pos + 1
      else
        value, stop = text:match(plain, pos)
        pos = pos + #value + 1
      end
      fields[#fields + 1] = value
      if stop ~= separator then return fields end
    end
  end
end

local function quote(value)
  if value:find('[",\n]') then return '"' .. value:gsub('"', '""') .. '"' end
  return value
end

-- Turns records into tables using the header line and a converter per column
local function readTable(text, converters)
  local nextRecord = records(text)
  local header, rows, errors = nextRecord(), {}, 0
  for record in nextRecord do
    local row, ok = {}, #record == #header
    for i, name in ipairs(header) do
      local convert = converters[name]
      local value = record[i]
      if convert and value then value = convert(value) end
      if value == nil then ok = false end
      row[name] = value
    end
    if ok then rows[#rows + 1] = row else errors = errors + 1 end
  end
  return rows, errors
end

------------------------------------------------------------------ report
local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function parseDate(s)
  local year, month, day = s:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  if not year then return nil end
  return { year = tonumber(year), month = tonumber(month), day = tonumber(day) }
end

-- 1234567 cents -> "12,345.67"
local function money(cents)
  local s = string.format("%d", math.floor(cents / 100))
  local count
  repeat s, count = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until count == 0
  return string.format("%s.%02d", s, cents % 100)
end

local function groupBy(rows, key)
  local groups, names = {}, {}
  for _, row in ipairs(rows) do
    local name = key(row)
    local group = groups[name]
    if not group then
      group = {}
      groups[name] = group
      names[#names + 1] = name
    end
    group[#group + 1] = row
  end
  table.sort(names)
  local i = 0
  return function()
    i = i + 1
    return names[i], groups[names[i]]
  end
end

local function total(rows)
  local units, amount = 0, 0
  for _, row in ipairs(rows) do
    units = units + row.units
    amount = amount + row.units * row.price
  end
  return units, amount
end

local function layout(lines, aligns)
  local widths = {}
  for _, line in ipairs(lines) do
    for i, cell in ipairs(line) do widths[i] = math.max(widths[i] or 0, #cell) end
  end
  local out = {}
  for n, line in ipairs(lines) do
    local cells = {}
    for i, cell in ipairs(line) do
      local pad = (" "):rep(widths[i] - #cell)
      cells[i] = aligns[i] == "right" and pad .. cell or cell .. pad
    end
    out[n] = trim(table.concat(cells, " | "))
  end
  return table.concat(out, "\n")
end

local function report(rows)
  local lines = { { "Region", "Quarter", "Product", "Units", "Amount" } }
  for region, inRegion in groupBy(rows, function(r) return r.region end) do
    for quarter, inQuarter in groupBy(inRegion, function(r)
      return string.format("%d Q%d", r.date.year, math.ceil(r.date.month / 3))
    end) do
      for product, sold in groupBy(inQuarter, function(r) return r.product end) do
        local units, amount = total(sold)
        lines[#lines + 1] = { region, quarter, product, string.format("%d", units), money(amount) }
      end
    end
    local units, amount = total(inRegion)
    lines[#lines + 1] = { region, "total", "", string.format("%d", units), money(amount) }
  end
  return layout(lines, { "left", "left", "left", "right", "right" })
end

------------------------------------------------------------------ sample data
local seed = 6502
local function random(n)
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end

local function makeCsv(count)
  local regions = { "North", "South", "East, inner", "East, outer", "West" }
  local products = { "Bolt 3/8\"", "Nut", "Washer, flat", "Hinge", " Bracket ", "Gear" }
  local out = { "date,region,product,units,price" }
  for i = 1, count do
    local date = string.format("%d-%02d-%02d", 2022 + random(2), random(12), random(28))
    if random(100) == 1 then date = "unknown" end
    out[i + 1] = table.concat({ date, quote(regions[random(#regions)]), quote(products[random(#products)]),
      string.format("%d", random(40)), string.format("%d.%02d", random(90), random(100) - 1) }, ",")
  end
  return table.concat(out, "\n") .. "\n"
end

local N = tonumber(arg and arg[1]) or 47000
local rows, errors = readTable(makeCsv(N), {
  date = parseDate,
  product = trim,
  units = tonumber,
  price = function(s) return math.floor(tonumber(s) * 100 + 0.5) end,
})
local text = report(rows)
local check = 0
for i = 1, #text do check = (check * 31 + text:byte(i)) % 1000003 end
local units, amount = total(rows)
print(string.format("csvreport rows=%d errors=%d units=%d amount=%s report=%d check=%d",
  #rows, errors, units, money(amount), #text, check))
