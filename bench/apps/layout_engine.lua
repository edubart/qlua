--@ other small=2
-- A box layout engine for a text user interface, written with the 30log class library:
-- labels, buttons, rows, columns and framed panels inherit from a widget class. N screens are
-- built, measured, placed, painted on a character canvas and hit tested.

--[[
Copyright (c) 2012 - 2014 Roland Yonaba

Permission is hereby granted, free of charge, to any person obtaining a
copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be included
in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
]]
-- 30log 0.9.1, https://luarocks.org/modules/yonaba/30log
local class = (function()
local assert, pairs, type, tostring, setmetatable = assert, pairs, type, tostring, setmetatable
local baseMt, _instances, _classes, class = {}, setmetatable({},{__mode='k'}), setmetatable({},{__mode='k'})
local function deep_copy(t, dest, aType)
  local t, r = t or {}, dest or {}
  for k,v in pairs(t) do
    if aType and type(v)==aType then r[k] = v elseif not aType then
      if type(v) == 'table' and k ~= "__index" then r[k] = deep_copy(v) else r[k] = v end
    end
  end; return r
end
local function instantiate(self,...)
  assert(_classes[self],'new() should be called from a class.')
  local instance = deep_copy(self) ; _instances[instance] = tostring(instance); setmetatable(instance,self)
  if self.__init then if type(self.__init) == 'table' then deep_copy(self.__init, instance) else self.__init(instance, ...) end; end; return instance
end
local function extends(self,extra_params)
  local heir = {}; _classes[heir] = tostring(heir); deep_copy(extra_params, deep_copy(self, heir));
  heir.__index, heir.super = heir, self; return setmetatable(heir,self)
end
baseMt = { __call = function (self,...) return self:new(...) end, __tostring = function(self,...)
  if _instances[self] then return ('object(of %s):<%s>'):format((rawget(getmetatable(self),'__name') or '?'), _instances[self]) end
  return _classes[self] and ('class(%s):<%s>'):format((rawget(self,'__name') or '?'),_classes[self]) or self
end}
class = function(attr)
  local c = deep_copy(attr) ; _classes[c] = tostring(c);
  c.include = function(self,include) assert(_classes[self], 'Mixins can only be used on classes.'); return deep_copy(include, self, 'function') end
  c.new, c.extends, c.__index, c.__call, c.__tostring = instantiate, extends, c, baseMt.__call, baseMt.__tostring;
  c.is = function(self, kind) local super; while true do super = getmetatable(super or self) ; if super == kind or super == nil then break end ; end;
  return kind and (super == kind) end; return setmetatable(c,baseMt)
end; return class
end)()

-- the program ------------------------------------------------------------
local n = tonumber(arg and arg[1]) or 300

local floor, max, min = math.floor, math.max, math.min

local seed = 2718
local function rnd(m)
  seed = seed * 16807 % 2147483647
  return seed % m + 1
end

local Widget = class()
Widget.__name = "Widget"
function Widget:__init() self.x, self.y, self.w, self.h = 0, 0, 0, 0 end
function Widget:measure() return 0, 0 end
function Widget:place(x, y, w, h) self.x, self.y, self.w, self.h = x, y, w, h end
function Widget:paint(canvas) end
function Widget:hit(px, py)
  if px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h then
    return self
  end
end
function Widget:count() return 1 end

local Label = Widget:extends()
Label.__name = "Label"
function Label:__init(text)
  Widget.__init(self)
  self.text = text
end
function Label:measure() return #self.text, 1 end
function Label:paint(canvas)
  if self.h < 1 then return end
  canvas:write(self.x, self.y, self.text:sub(1, self.w))
end

local Button = Label:extends()
Button.__name = "Button"
function Button:measure() return #self.text + 2, 1 end
function Button:paint(canvas)
  if self.h < 1 or self.w < 2 then return end
  canvas:write(self.x, self.y, "<" .. self.text:sub(1, self.w - 2) .. ">")
end

local Box = Widget:extends()
Box.__name = "Box"
function Box:__init(gap)
  Widget.__init(self)
  self.children = {}
  self.gap = gap or 0
end
function Box:add(child)
  self.children[#self.children + 1] = child
  return self
end
function Box:paint(canvas)
  for _, child in ipairs(self.children) do child:paint(canvas) end
end
function Box:hit(px, py)
  if not Widget.hit(self, px, py) then return end
  for i = #self.children, 1, -1 do
    local found = self.children[i]:hit(px, py)
    if found then return found end
  end
  return self
end
function Box:count()
  local total = 1
  for _, child in ipairs(self.children) do total = total + child:count() end
  return total
end

local Row = Box:extends()
Row.__name = "Row"
function Row:measure()
  local w, h = 0, 0
  for i, child in ipairs(self.children) do
    local cw, ch = child:measure()
    w = w + cw + (i > 1 and self.gap or 0)
    h = max(h, ch)
  end
  return w, h
end
function Row:place(x, y, w, h)
  Widget.place(self, x, y, w, h)
  local natural = self:measure()
  local spare = max(0, w - natural)
  local count = #self.children
  local cx = x
  for i, child in ipairs(self.children) do
    local cw, ch = child:measure()
    cw = cw + floor(spare / count) + (i <= spare % count and 1 or 0)
    cw = max(0, min(cw, x + w - cx))
    child:place(cx, y, cw, min(ch, h))
    cx = min(x + w, cx + cw + self.gap)
  end
end

local Column = Box:extends()
Column.__name = "Column"
function Column:measure()
  local w, h = 0, 0
  for i, child in ipairs(self.children) do
    local cw, ch = child:measure()
    w = max(w, cw)
    h = h + ch + (i > 1 and self.gap or 0)
  end
  return w, h
end
function Column:place(x, y, w, h)
  Widget.place(self, x, y, w, h)
  local cy = y
  for _, child in ipairs(self.children) do
    local _, ch = child:measure()
    ch = max(0, min(ch, y + h - cy))
    child:place(x, cy, w, ch)
    cy = min(y + h, cy + ch + self.gap)
  end
end

local Panel = Column:extends()
Panel.__name = "Panel"
function Panel:__init(title)
  Column.__init(self, 0)
  self.title = title
end
function Panel:measure()
  local w, h = Column.measure(self)
  return max(w, #self.title + 2) + 2, h + 2
end
function Panel:place(x, y, w, h)
  Column.place(self, x + 1, y + 1, max(0, w - 2), max(0, h - 2))
  Widget.place(self, x, y, w, h)
end
function Panel:paint(canvas)
  if self.w < 2 or self.h < 2 then return end
  local edge = "+" .. string.rep("-", self.w - 2) .. "+"
  canvas:write(self.x, self.y, edge)
  canvas:write(self.x + 2, self.y, self.title:sub(1, max(0, self.w - 4)))
  for row = self.y + 1, self.y + self.h - 2 do
    canvas:write(self.x, row, "|")
    canvas:write(self.x + self.w - 1, row, "|")
  end
  canvas:write(self.x, self.y + self.h - 1, edge)
  Box.paint(self, canvas)
end

local Canvas = class()
Canvas.__name = "Canvas"
function Canvas:__init(w, h)
  self.w, self.h = w, h
  self.cells = {}
  for i = 1, w * h do self.cells[i] = " " end
end
function Canvas:write(x, y, text)
  if y < 0 or y >= self.h then return end
  for i = 1, #text do
    local cx = x + i - 1
    if cx >= 0 and cx < self.w then
      self.cells[y * self.w + cx + 1] = text:sub(i, i)
    end
  end
end
function Canvas:lines()
  local out = {}
  for y = 0, self.h - 1 do
    out[#out + 1] = table.concat(self.cells, "", y * self.w + 1, (y + 1) * self.w)
  end
  return out
end

local words = { "open", "save", "quit", "help", "user", "status", "network", "disk", "queue", "ok", "cancel", "retry" }

local function randomTree(depth)
  local r = rnd(10)
  if depth >= 3 or (depth > 1 and r <= 4) then
    if r % 2 == 0 then return Button(words[rnd(#words)]) end
    return Label(words[rnd(#words)] .. " " .. rnd(999))
  end
  local box
  if r <= 3 then
    box = Row(1)
  elseif r <= 6 then
    box = Column(rnd(2) - 1)
  else
    box = Panel(words[rnd(#words)])
  end
  for _ = 1, 1 + rnd(3) do box:add(randomTree(depth + 1)) end
  return box
end

local WIDTH, HEIGHT = 100, 40
local widgets, ink, hash = 0, 0, 0
local hits = { Label = 0, Button = 0, Box = 0, none = 0 }

for screen = 1, n do
  local root = Panel("screen " .. screen)
  for _ = 1, 3 do
    local row = Row(1)
    for _ = 1, 2 do row:add(randomTree(1)) end
    root:add(row)
  end

  local canvas = Canvas(WIDTH, HEIGHT)
  root:place(0, 0, WIDTH, HEIGHT)
  root:paint(canvas)
  widgets = widgets + root:count()

  local lines = canvas:lines()
  assert(#lines == HEIGHT and #lines[1] == WIDTH)
  for y, line in ipairs(lines) do
    local blanks = select(2, line:gsub(" ", ""))
    ink = ink + WIDTH - blanks
    hash = (hash * 131 + line:byte(1 + (y * 7) % WIDTH) + #line:match("^(.-)%s*$")) % 1000000007
  end

  for _ = 1, 60 do
    local target = root:hit(rnd(WIDTH) - 1, rnd(HEIGHT) - 1)
    if not target then
      hits.none = hits.none + 1
    elseif target:is(Button) then
      hits.Button = hits.Button + 1
    elseif target:is(Label) then
      hits.Label = hits.Label + 1
    else
      assert(target:is(Box))
      hits.Box = hits.Box + 1
    end
  end
end

assert(hits.none == 0, "the root panel covers the screen")
print(string.format("screens %d widgets %d ink %d", n, widgets, ink))
print(string.format("hits label %d button %d box %d", hits.Label, hits.Button, hits.Box))
print(string.format("hash %d", hash))
