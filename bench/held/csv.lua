-- CSV round trip: builds CSV text of sales records (quoted fields with
-- embedded commas and doubled quotes, integers, decimals), parses it back
-- with string.find/string.sub into rows of fields, converts the numeric
-- columns with tonumber and aggregates per region.

local N = tonumber(arg and arg[1]) or 28

local seed = 12345
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local regions = { "North", "South", "East", "West", "Central" }
local products = { "widget", "gadget, large", "doohickey", 'the "best" thing',
                   "sprocket", "gizmo", "thingamajig, deluxe", "whatsit" }
local names = { "Smith", "O'Brien", "Garcia", "Nguyen", "Muller, Jr.",
                "Ivanova", "Okafor", 'Lee "Ace"', "Rossi", "Kim" }

-- Quote a field if it contains a comma, a quote or a newline.
local function csv_field(s)
  if s:find('[,"\n]') then
    return '"' .. s:gsub('"', '""') .. '"'
  end
  return s
end

local function build_csv(nrows)
  local lines = { "id,region,customer,product,quantity,unit_price,discount" }
  for i = 1, nrows do
    local qty = 1 + rand(50)
    local cents = 99 + rand(20000)
    local fields = {
      string.format("%d", i),
      regions[1 + rand(#regions)],
      csv_field(names[1 + rand(#names)]),
      csv_field(products[1 + rand(#products)]),
      string.format("%d", qty),
      string.format("%d.%02d", math.floor(cents / 100), cents % 100),
      string.format("0.%d", rand(4) * 5),
    }
    lines[#lines + 1] = table.concat(fields, ",")
  end
  return table.concat(lines, "\n") .. "\n"
end

-- Parse one line starting at position pos; returns the fields and the
-- position just after the line's terminating newline.
local function parse_line(text, pos)
  local fields = {}
  while true do
    if text:sub(pos, pos) == '"' then
      -- Quoted field: scan for the closing quote, handling "" escapes.
      local parts = {}
      local i = pos + 1
      while true do
        local q = text:find('"', i, true)
        if not q then error("unterminated quoted field") end
        parts[#parts + 1] = text:sub(i, q - 1)
        if text:sub(q + 1, q + 1) == '"' then
          parts[#parts + 1] = '"'
          i = q + 2
        else
          pos = q + 1
          break
        end
      end
      fields[#fields + 1] = table.concat(parts)
    else
      local stop = text:find("[,\n]", pos)
      fields[#fields + 1] = text:sub(pos, stop - 1)
      pos = stop
    end
    local c = text:sub(pos, pos)
    if c == "\n" then
      return fields, pos + 1
    elseif c == "," then
      pos = pos + 1
    else
      error("malformed CSV at " .. pos)
    end
  end
end

local function parse_csv(text)
  local rows = {}
  local pos = 1
  local len = #text
  while pos <= len do
    local fields
    fields, pos = parse_line(text, pos)
    rows[#rows + 1] = fields
  end
  return rows
end

local function aggregate(rows)
  local header = rows[1]
  local col = {}
  for i, name in ipairs(header) do
    col[name] = i
  end
  local by_region = {}
  local quoted_names = 0
  for r = 2, #rows do
    local row = rows[r]
    local qty = tonumber(row[col.quantity])
    local price = tonumber(row[col.unit_price])
    local discount = tonumber(row[col.discount])
    local region = row[col.region]
    local acc = by_region[region]
    if not acc then
      acc = { count = 0, units = 0, revenue = 0 }
      by_region[region] = acc
    end
    acc.count = acc.count + 1
    acc.units = acc.units + qty
    acc.revenue = acc.revenue + qty * price * (1 - discount)
    if row[col.customer]:find('[,"]') then
      quoted_names = quoted_names + 1
    end
  end
  return by_region, quoted_names
end

local total_rows, total_units, total_revenue, total_quoted = 0, 0, 0, 0
local check = 0
for round = 1, N do
  local text = build_csv(4000)
  local rows = parse_csv(text)
  if #rows ~= 4001 or #rows[2] ~= 7 then error("wrong row count") end
  -- Round-trip check on one row: re-encoding gives the original line.
  local sample = rows[1 + round]
  local reencoded = {}
  for i, f in ipairs(sample) do reencoded[i] = csv_field(f) end
  local line = table.concat(reencoded, ",") .. "\n"
  if not text:find(line, 1, true) then error("round trip failed") end

  local by_region, quoted = aggregate(rows)
  total_quoted = total_quoted + quoted
  for i, name in ipairs(regions) do
    local acc = by_region[name]
    if acc then
      total_rows = total_rows + acc.count
      total_units = total_units + acc.units
      total_revenue = total_revenue + acc.revenue
      check = (check * 7 + acc.count * i + acc.units) % 1000000007
    end
  end
end

print(string.format("csv rows=%d units=%d quoted=%d revenue=%.2f check=%d",
  total_rows, total_units, total_quoted, total_revenue, check))
