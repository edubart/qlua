--@ other small=36
-- Plain text formatter: paragraphs with justified lines, bullet lists, tables and
-- two-column pages with a running header, from a light markup.

local COPIES = tonumber(arg and arg[1]) or 1500

local source = [[
= The Harbour Museum
The museum was opened in 1931 in the former rope works, a long brick building beside the inner harbour. For many years it showed little more than anchors and paintings; today its workshop restores wooden boats, and visitors can watch the shipwrights at work on weekdays.

* Open daily from ten to five, closed on Mondays in winter
* Children under twelve enter free when they come with an adult who is reasonably well behaved

| Boat | Built | Length | Condition
| Anna Maria | 1887 | 14.2 m | afloat
| Zeemeeuw | 1902 | 9.8 m | under repair

= Restoring the Hope
When the Hope was lifted out of the mud her planks were so soft that a finger could be pushed through them. The first two years were spent on drawings and on finding oak of the right curve. Nobody expected the keel to be sound, but it was, and it still carries the marks of the adze.
The work is paid for by gifts, by the shop, and by an annual dinner at which the same speech is given every year to great applause.

| Year | Work | Hours
| 2015 | Survey and drawings | 1200
| 2017 | Keel and stem | 2440
]]

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function split(s, sep)
  local out, from = {}, 1
  while true do
    local a, b = s:find(sep, from, true)
    if not a then break end
    out[#out + 1] = s:sub(from, a - 1)
    from = b + 1
  end
  out[#out + 1] = s:sub(from)
  return out
end

local function pad(s, width, align)
  local gap = width - #s
  if gap <= 0 then return s end
  if align == "right" then return string.rep(" ", gap) .. s end
  local left = align == "center" and math.floor(gap / 2) or 0
  return string.rep(" ", left) .. s .. string.rep(" ", gap - left)
end

-- minimum raggedness, like a word processor with patience
local function breakLines(words, width)
  local n = #words
  local cost, prev = { [0] = 0 }, {}
  for j = 1, n do
    cost[j] = math.huge
    local len = -1
    for i = j, 1, -1 do
      len = len + #words[i] + 1
      if len > width and i < j then break end
      local slack = math.max(0, width - len)
      local c = cost[i - 1] + (j == n and 0 or slack * slack * slack)
      if c < cost[j] then cost[j], prev[j] = c, i end
    end
  end
  local lines, j = {}, n
  while j > 0 do
    local line = {}
    for k = prev[j], j do line[#line + 1] = words[k] end
    table.insert(lines, 1, line)
    j = prev[j] - 1
  end
  return lines
end

local function justify(line, width, left)
  local letters = 0
  for _, w in ipairs(line) do letters = letters + #w end
  local gaps = #line - 1
  if gaps == 0 then return line[1] end
  local space = width - letters
  local each, extra = math.floor(space / gaps), space % gaps
  local out = {}
  for i, w in ipairs(line) do
    out[#out + 1] = w
    if i <= gaps then
      local wide = left and i > gaps - extra or not left and i <= extra
      out[#out + 1] = string.rep(" ", each + (wide and 1 or 0))
    end
  end
  return table.concat(out)
end

local Block = {}
Block.__index = Block
function Block.extend()
  local c = setmetatable({}, { __index = Block })
  c.__index = c
  return c
end
function Block:keepTogether() return false end

local Heading, Paragraph, Bullet, Grid = Block.extend(), Block.extend(), Block.extend(), Block.extend()

function Heading:render(width)
  local t = self.text:upper()
  return { pad(t, width, "center"), pad(string.rep("=", #t), width, "center") }
end
function Heading:keepTogether() return true end
function Paragraph:render(width)
  local words = {}
  for w in self.text:gmatch("%S+") do words[#words + 1] = w end
  local out = {}
  local lines = breakLines(words, width)
  for i, l in ipairs(lines) do
    out[i] = i == #lines and table.concat(l, " ") or justify(l, width, i % 2 == 0)
  end
  return out
end

function Bullet:render(width)
  local inner = Paragraph.render(self, width - 3)
  for i, l in ipairs(inner) do inner[i] = (i == 1 and " - " or "   ") .. l end
  return inner
end

function Grid:keepTogether() return true end
function Grid:render(width)
  local widths, numeric = {}, {}
  for r, row in ipairs(self.rows) do
    for c, cell in ipairs(row) do
      widths[c] = math.max(widths[c] or 0, #cell)
      if r > 1 then numeric[c] = numeric[c] ~= false and cell:match("^%d[%d%.]*") ~= nil end
    end
  end
  local out = {}
  for r, row in ipairs(self.rows) do
    local cells = {}
    for c, cell in ipairs(row) do cells[c] = pad(cell, widths[c], numeric[c] and "right" or "left") end
    out[#out + 1] = table.concat(cells, " | "):sub(1, width)
    if r == 1 then out[#out + 1] = out[1]:gsub("[^|]", "-"):gsub("|", "+") end
  end
  return out
end

local function parse(text)
  local blocks = {}
  for _, line in ipairs(split(text, "\n")) do
    line = trim(line)
    local mark, rest = line:match("^([=*|])%s*(.*)$")
    if mark == "=" or mark == "*" then
      blocks[#blocks + 1] = setmetatable({ text = rest }, mark == "=" and Heading or Bullet)
    elseif mark == "|" then
      local row = split(rest, "|")
      for i, cell in ipairs(row) do row[i] = trim(cell) end
      local last = blocks[#blocks]
      if last and last.rows then
        last.rows[#last.rows + 1] = row
      else
        blocks[#blocks + 1] = setmetatable({ rows = { row } }, Grid)
      end
    elseif line ~= "" then
      blocks[#blocks + 1] = setmetatable({ text = line }, Paragraph)
    end
  end
  return blocks
end

local function paginate(blocks, width, height, title)
  local columns, col = {}, {}
  for _, b in ipairs(blocks) do
    local lines = b:render(width)
    if b:keepTogether() and #col + #lines + 2 > height and #col > 0 then
      columns[#columns + 1], col = col, {}
    end
    for _, l in ipairs(lines) do
      if #col == height then columns[#columns + 1], col = col, {} end
      col[#col + 1] = l
    end
    if #col > 0 and #col < height then col[#col + 1] = "" end
  end
  if #col > 0 then columns[#columns + 1] = col end
  local pages = {}
  for c = 1, #columns, 2 do
    local a, b = columns[c], columns[c + 1] or {}
    local page = { pad(string.format("%s - page %d", title, #pages + 1), width * 2 + 3, "right") }
    for i = 1, height do page[#page + 1] = pad(a[i] or "", width) .. "   " .. pad(b[i] or "", width) end
    pages[#pages + 1] = table.concat(page, "\n")
  end
  return pages
end

local sum, count = 0, 0
for copy = 1, COPIES do
  local pages = paginate(parse(source), 36 + copy % 12, 30, "Museum News")
  for _, p in ipairs(pages) do
    count = count + 1
    for i = 1, #p, 5 do sum = (sum * 31 + p:byte(i)) % 1000000007 end
  end
  if copy == 1 then print(pages[1]:match("^[^\n]*\n[^\n]*\n[^\n]*\n[^\n]*\n[^\n]*")) end
end
print(string.format("%d pages, checksum %d", count, sum))
