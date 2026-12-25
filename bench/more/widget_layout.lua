--@ other small=4
-- A text mode user interface: a hierarchy of widget classes (inheritance with
-- calls to the parent's methods) that measure, arrange and draw themselves on a
-- canvas of characters, and pass clicks up to their parents.

local windows = tonumber(arg and arg[1]) or 400

local Object = {}
Object.__index = Object

function Object:extend()
  local class = {}
  for k, v in pairs(self) do
    if type(k) == "string" and k:sub(1, 2) == "__" then class[k] = v end
  end
  class.__index = class
  class.super = self
  return setmetatable(class, { __index = self, __call = function(cls, ...)
    local object = setmetatable({}, cls)
    object:init(...)
    return object
  end })
end

function Object:init() end

local Canvas = Object:extend()

function Canvas:init(width, height)
  self.width, self.height, self.rows = width, height, {}
  for y = 1, height do
    self.rows[y] = {}
    for x = 1, width do self.rows[y][x] = " " end
  end
end

function Canvas:text(x, y, s)
  local row = self.rows[y]
  if not row then error("drawing outside of the canvas") end
  for i = 1, #s do row[x + i - 1] = s:sub(i, i) end
end

function Canvas:__tostring()
  local lines = {}
  for y, row in ipairs(self.rows) do lines[y] = table.concat(row) end
  return table.concat(lines, "\n")
end

-- Widgets -----------------------------------------------------------------------

local Widget = Object:extend()

function Widget:init(options)
  for name, value in pairs(options or {}) do
    if type(name) == "string" then self[name] = value end
  end
  self.children = {}
  for _, child in ipairs(options or {}) do self:add(child) end
end

function Widget:add(child)
  child.parent = self
  self.children[#self.children + 1] = child
end

function Widget:measure() return 0, 0 end

function Widget:arrange(x, y, width, height)
  self.x, self.y, self.width, self.height = x, y, width, height
end

function Widget:draw(canvas)
  for _, child in ipairs(self.children) do child:draw(canvas) end
end

function Widget:contains(x, y)
  return x >= self.x and y >= self.y and x < self.x + self.width and y < self.y + self.height
end

function Widget:find(x, y)
  if not self:contains(x, y) then return nil end
  for _, child in ipairs(self.children) do
    local hit = child:find(x, y)
    if hit then return hit end
  end
  return self
end

function Widget:handle(event)
  if self.on_click and self:on_click(event) then return self end
  return self.parent and self.parent:handle(event)
end

local Label = Widget:extend()

function Label:wrap(limit)
  local lines, line = {}, ""
  for word in self.text:gmatch("%S+") do
    if line == "" then
      line = word
    elseif #line + 1 + #word <= limit then
      line = line .. " " .. word
    else
      lines[#lines + 1] = line
      line = word
    end
  end
  lines[#lines + 1] = line
  return lines
end

function Label:measure()
  local width = 0
  self.lines = self:wrap(self.limit or 30)
  for _, line in ipairs(self.lines) do width = math.max(width, #line) end
  return width, #self.lines
end

function Label:draw(canvas)
  for i, line in ipairs(self.lines) do canvas:text(self.x, self.y + i - 1, line) end
end

local Button = Label:extend()

function Button:measure()
  local width, height = Button.super.measure(self)
  return width + 4, height
end

function Button:draw(canvas)
  local text = self.lines[1]
  canvas:text(self.x, self.y, "[ " .. text .. (" "):rep(self.width - 4 - #text) .. " ]")
end

function Button:on_click(event)
  self.pressed = (self.pressed or 0) + 1
  return not event.shared
end

local CheckBox = Button:extend()

function CheckBox:draw(canvas)
  canvas:text(self.x, self.y, "(" .. (self.checked and "x" or " ") .. ") " .. self.lines[1])
end

function CheckBox:on_click(event)
  self.checked = not self.checked
  return CheckBox.super.on_click(self, event)
end

-- Children side by side or below each other; `stretch` shares the space left.
local Box = Widget:extend()
Box.gap = 1

function Box:measure()
  local along, across = 0, 0
  for i, child in ipairs(self.children) do
    local w, h = child:measure()
    child.want_width, child.want_height = w, h
    if not self.horizontal then w, h = h, w end
    along = along + w + (i > 1 and self.gap or 0)
    across = math.max(across, h)
  end
  self.along = along
  if self.horizontal then return along, across end
  return across, along
end

function Box:arrange(x, y, width, height)
  Box.super.arrange(self, x, y, width, height)
  local stretchy = 0
  for _, child in ipairs(self.children) do stretchy = stretchy + (child.stretch or 0) end
  local spare = (self.horizontal and width or height) - self.along
  for _, child in ipairs(self.children) do
    local extra = 0
    if child.stretch then
      extra = math.floor(spare * child.stretch / stretchy)
      spare, stretchy = spare - extra, stretchy - child.stretch
    end
    if self.horizontal then
      child:arrange(x, y, child.want_width + extra, height)
      x = x + child.width + self.gap
    else
      child:arrange(x, y, width, child.want_height + extra)
      y = y + child.height + self.gap
    end
  end
end

local Row = Box:extend()
Row.horizontal = true
Row.gap = 2

local Column = Box:extend()
Column.gap = 0

local Panel = Column:extend()

function Panel:measure()
  local width, height = Panel.super.measure(self)
  return math.max(width, #self.title + 2) + 4, height + 2
end

function Panel:arrange(x, y, width, height)
  Panel.super.arrange(self, x + 2, y + 1, width - 4, height - 2)
  Widget.arrange(self, x, y, width, height)
end

function Panel:draw(canvas)
  local line = "+" .. ("-"):rep(self.width - 2) .. "+"
  canvas:text(self.x, self.y, line)
  canvas:text(self.x + 2, self.y, " " .. self.title .. " ")
  for y = self.y + 1, self.y + self.height - 2 do
    canvas:text(self.x, y, "|")
    canvas:text(self.x + self.width - 1, y, "|")
  end
  canvas:text(self.x, self.y + self.height - 1, line)
  Panel.super.draw(self, canvas)
end

function Panel:on_click()
  self.clicks = (self.clicks or 0) + 1
  return true
end

-- Every child must lie inside its parent and not overlap the one before.
local function check(widget)
  local previous
  for _, c in ipairs(widget.children) do
    if c.x < widget.x or c.y < widget.y or c.x + c.width > widget.x + widget.width
      or c.y + c.height > widget.y + widget.height then error("child outside of its parent") end
    if previous and c.x < previous.x + previous.width and c.y < previous.y + previous.height then
      error("children overlap")
    end
    previous = c
    check(c)
  end
end

local seed = 640480
local function random(k)
  seed = seed * 16807 % 2147483647
  return seed % k + 1
end

local texts = {
  "Name of the file to open", "Save", "Cancel this operation", "Show hidden files and folders in the list",
  "OK", "Colours", "The quick brown fox jumps over the lazy dog and runs away", "Volume", "Print two pages on each sheet",
}
local makers = {
  function(text) return Label { text = text, limit = 14 + random(12) } end,
  function(text) return Button { text = text, stretch = random(3) > 1 and random(2) or nil } end,
  function(text) return CheckBox { text = text, checked = random(2) == 1 } end,
}

local function build(depth)
  if depth == 0 then return makers[random(#makers)](texts[random(#texts)]) end
  local children = {}
  for i = 1, 1 + random(2) do children[i] = build(depth - 1) end
  local kind = random(4)
  if kind == 1 then
    children.title = "Panel " .. #children
    return Panel(children)
  end
  return (kind == 2 and Column or Row)(children)
end

local hash, clicks, characters, last = 0, 0, 0, nil
for w = 1, windows do
  local window = Panel { title = "Window " .. w, build(3) }
  local canvas
  for frame = 1, 3 do
    local width, height = window:measure()
    window:arrange(1, 1, width + 4 * frame, height + 1)
    check(window)
    canvas = Canvas(window.width, window.height)
    window:draw(canvas)
    local picture = tostring(canvas)
    characters = characters + #picture
    for line in picture:gmatch("[^\n]+") do
      if #line ~= window.width then error("line of wrong length") end
      hash = (hash * 31 + #line:gsub(" ", "") * 7 + line:byte(random(#line))) % 1000000007
    end
    for i = 1, 100 do
      local hit = window:find(random(window.width), random(window.height))
      local handled = hit:handle({ shared = i % 5 == 0 })
      clicks = (clicks * 7 + handled.x * handled.y) % 1000000007
    end
  end
  if not last or #tostring(canvas) < #last then last = tostring(canvas) end
end

print(last)
print(string.format("%d windows, %d characters, hash %d, clicks %d", windows, characters, hash, clicks))
