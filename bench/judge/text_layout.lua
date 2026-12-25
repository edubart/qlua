--@ other small=43
-- Plain-text page layout: greedy and balanced paragraph wrapping, justification,
-- two-column pages, boxes and simple tables.

local PAGES = tonumber(arg and arg[1]) or 2300

local words = {}
for w in ([[the lighthouse keeper counted every ship that passed beyond the grey
harbour and wrote their names in a narrow book nobody else would ever read because
winter evenings were long and lamp oil was cheap although paper had become
extraordinarily expensive since the merchants moved their warehouses upriver]]):gmatch("%a+") do
  words[#words + 1] = w
end

local seed = 97
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n + 1
end

local function paragraph(length)
  local out = {}
  local fresh = true
  for i = 1, length do
    local w = words[rand(#words)]
    if fresh then w = w:sub(1, 1):upper() .. w:sub(2) end
    fresh = false
    if i == length or rand(11) == 1 then
      w = w .. "."
      fresh = true
    elseif rand(9) == 1 then
      w = w .. ","
    end
    out[i] = w
  end
  return table.concat(out, " ")
end

local function split(text)
  local list = {}
  for w in text:gmatch("%S+") do list[#list + 1] = w end
  return list
end

local function wrapGreedy(text, width)
  local lines, line = {}, ""
  for _, w in ipairs(split(text)) do
    if line == "" then
      line = w
    elseif #line + 1 + #w <= width then
      line = line .. " " .. w
    else
      lines[#lines + 1] = line
      line = w
    end
  end
  if line ~= "" then lines[#lines + 1] = line end
  return lines
end

-- minimise the squared slack of all lines but the last
local function wrapBalanced(text, width)
  local list = split(text)
  local n = #list
  local cost, nextBreak = { [n + 1] = 0 }, {}
  for i = n, 1, -1 do
    local len, best = -1, math.huge
    for j = i, n do
      len = len + 1 + #list[j]
      if len > width then break end
      local slack = width - len
      local c = (j == n and 0 or slack * slack) + cost[j + 1]
      if c < best then best, nextBreak[i] = c, j + 1 end
    end
    cost[i] = best
  end
  local lines, i = {}, 1
  while i <= n do
    lines[#lines + 1] = table.concat(list, " ", i, nextBreak[i] - 1)
    i = nextBreak[i]
  end
  return lines, cost[1]
end

local function justify(line, width)
  local list = split(line)
  local gaps = #list - 1
  if gaps == 0 then return line .. (" "):rep(width - #line) end
  local spare = width - #line
  local each, extra = math.floor(spare / gaps), spare % gaps
  local out = {}
  for i, w in ipairs(list) do
    out[#out + 1] = w
    if i <= gaps then out[#out + 1] = (" "):rep(1 + each + (i <= extra and 1 or 0)) end
  end
  return table.concat(out)
end

local function pad(s, width, align)
  local space = width - #s
  if space <= 0 then return s:sub(1, width) end
  if align == "right" then return (" "):rep(space) .. s end
  if align == "center" then
    local left = math.floor(space / 2)
    return (" "):rep(left) .. s .. (" "):rep(space - left)
  end
  return s .. (" "):rep(space)
end

local function columns(lines, width, gutter)
  local half = math.ceil(#lines / 2)
  local out = {}
  for i = 1, half do
    out[i] = pad(lines[i], width) .. (" "):rep(gutter) .. pad(lines[half + i] or "", width)
  end
  return out
end

local function box(title, lines, width)
  local out = { "+" .. pad("[ " .. title .. " ]", width + 2, "center"):gsub(" ", "-") .. "+" }
  for _, l in ipairs(lines) do out[#out + 1] = "| " .. pad(l, width) .. " |" end
  out[#out + 1] = "+" .. ("-"):rep(width + 2) .. "+"
  return out
end

local function tabulate(rows, aligns)
  local widths = {}
  for _, row in ipairs(rows) do
    for c, cell in ipairs(row) do widths[c] = math.max(widths[c] or 0, #cell) end
  end
  local out = {}
  for r, row in ipairs(rows) do
    local cells = {}
    for c, cell in ipairs(row) do cells[c] = pad(cell, widths[c], aligns[c]) end
    out[r] = table.concat(cells, " | ")
  end
  return out
end

local function append(page, ...)
  for i = 1, select("#", ...) do
    for _, l in ipairs((select(i, ...))) do page[#page + 1] = l end
    page[#page + 1] = ""
  end
end

local hash, lineCount, slack, last = 7, 0, 0, nil
for p = 1, PAGES do
  local page = {}
  local intro, penalty = wrapBalanced(paragraph(60 + p % 30), 64)
  slack = slack + penalty
  for i = 1, #intro - 1 do intro[i] = justify(intro[i], 64) end
  local body = wrapGreedy(paragraph(110), 30)
  local rows = { { "item", "length", "seen" } }
  for i = 1, 6 do
    local w = words[rand(#words)]
    rows[#rows + 1] = { w, tostring(#w), string.format("%.1f%%", rand(1000) / 10) }
  end
  append(page, { pad("Page " .. p, 64, "center") }, intro, columns(body, 30, 4),
    box("Note " .. p, wrapGreedy(paragraph(25), 40), 40),
    tabulate(rows, { "left", "right", "right" }))
  lineCount = lineCount + #page
  last = table.concat(page, "\n")
  for _, l in ipairs(page) do
    hash = (hash * 33 + #l * 7 + (l:byte(-1) or 0) + select(2, l:gsub("e", ""))) % 1000000007
  end
end
print(last:match("[^\n]*Note.-\n"):sub(1, -2))
print(string.format("pages %d lines %d slack %d hash %d", PAGES, lineCount, slack, hash))
