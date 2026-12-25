--@ numeric small=9
-- Milling machine planner: reads small part programs (G0 G1 G2 G3), cuts arcs in
-- chords, limits the speed in corners by looking ahead, and estimates time and wear.

local PARTS = tonumber(arg and arg[1]) or 460

local machine = { accel = 450, rapid = 250, junction = 0.02, tolerance = 0.005 }

local Tool = {}
Tool.__index = Tool

function Tool.new(diameter, teeth, life)
  return setmetatable({ d = diameter, z = teeth, life = life, wear = 0, cut = 0, changes = 0 }, Tool)
end

-- Taylor tool life: v * T^n = c
function Tool:use(seconds, feed, rpm)
  local v = math.pi * self.d * rpm / 1000
  local chip = feed * 60 / (rpm * self.z)
  local minutes = (self.life / v) ^ 4 * (0.05 / math.max(chip, 0.01)) ^ 0.6
  self.wear = self.wear + seconds / 60 / minutes
  if self.wear > 1 then
    self.wear = 0
    self.changes = self.changes + 1
  end
end

local function pocket(x, y, w, h, depth, step)
  local lines = {}
  local function add(...) lines[#lines + 1] = string.format(...) end
  add("G0 Z5")
  add("G0 X%.3f Y%.3f", x, y)
  local z = 0
  while z < depth - 1e-9 do
    z = math.min(depth, z + 2)
    add("G1 Z%.3f F300", -z)
    local inset = 0
    while inset < math.min(w, h) / 2 - 3 do
      local x0, y0, x1, y1 = x + inset, y + inset, x + w - inset, y + h - inset
      add("G1 X%.3f Y%.3f F1200", x0 + 2, y0)
      add("G1 X%.3f", x1 - 2)
      add("G3 X%.3f Y%.3f I0 J2", x1, y0 + 2)
      add("G1 Y%.3f", y1 - 2)
      add("G3 X%.3f Y%.3f I-2 J0", x1 - 2, y1)
      add("G1 X%.3f", x0 + 2)
      add("G3 X%.3f Y%.3f I0 J-2", x0, y1 - 2)
      add("G1 Y%.3f", y0 + 2)
      add("G3 X%.3f Y%.3f I2 J0", x0 + 2, y0)
      inset = inset + step
    end
  end
  add("G0 Z5")
  return lines
end

local function parseLine(line)
  local words = {}
  for letter, value in line:gmatch("(%u)(%-?[%d%.]+)") do
    words[letter] = tonumber(value)
  end
  return words
end

local function addSegment(path, p, x, y, z, feed)
  local dx, dy, dz = x - p.x, y - p.y, z - p.z
  local len = math.sqrt(dx * dx + dy * dy + dz * dz)
  if len > 1e-6 then
    path[#path + 1] = { ux = dx / len, uy = dy / len, uz = dz / len, len = len, feed = feed, cutting = z < 0 }
  end
  p.x, p.y, p.z = x, y, z
end

local function arc(path, p, w, x, y, z, feed, ccw)
  local cx, cy = p.x + (w.I or 0), p.y + (w.J or 0)
  local r = math.sqrt((p.x - cx) ^ 2 + (p.y - cy) ^ 2)
  local function angle(ax, ay)
    local a = math.acos(math.max(-1, math.min(1, (ax - cx) / r)))
    return ay < cy and -a or a
  end
  local a0, a1 = angle(p.x, p.y), angle(x, y)
  if ccw then
    if a1 <= a0 + 1e-9 then a1 = a1 + 2 * math.pi end
  elseif a1 >= a0 - 1e-9 then
    a1 = a1 - 2 * math.pi
  end
  local step = 2 * math.acos(1 - machine.tolerance / r)
  local n = math.max(2, math.ceil(math.abs(a1 - a0) / step))
  for i = 1, n - 1 do
    local a = a0 + (a1 - a0) * i / n
    addSegment(path, p, cx + r * math.cos(a), cy + r * math.sin(a), z, feed)
  end
  addSegment(path, p, x, y, z, feed)
end

local function interpret(lines)
  local path, p, feed = {}, { x = 0, y = 0, z = 5 }, 10
  for _, line in ipairs(lines) do
    local w = parseLine(line)
    if w.F then feed = w.F / 60 end
    local x, y, z = w.X or p.x, w.Y or p.y, w.Z or p.z
    if w.G == 0 then
      addSegment(path, p, x, y, z, machine.rapid)
    elseif w.G == 1 then
      addSegment(path, p, x, y, z, feed)
    elseif w.G == 2 or w.G == 3 then
      arc(path, p, w, x, y, z, feed, w.G == 3)
    else
      error("unknown code in line: " .. line, 0)
    end
  end
  return path
end

-- speed at the joint of two segments, from the allowed deviation
local function junctionSpeed(a, b)
  local cosine = -(a.ux * b.ux + a.uy * b.uy + a.uz * b.uz)
  if cosine > 0.9999 then return 0 end
  local top = math.min(a.feed, b.feed)
  if cosine < -0.9999 then return top end
  local half = math.sqrt((1 - cosine) / 2)
  return math.min(top, math.sqrt(machine.accel * machine.junction * half / (1 - half)))
end

local function plan(path)
  local n = #path
  path[1].entry = 0
  for i = 2, n do path[i].entry = junctionSpeed(path[i - 1], path[i]) end
  local exit = 0
  for i = n, 1, -1 do
    local s = path[i]
    s.entry = math.min(s.entry, math.sqrt(exit * exit + 2 * machine.accel * s.len))
    exit = s.entry
  end
  for i = 1, n - 1 do
    local s = path[i]
    path[i + 1].entry = math.min(path[i + 1].entry, math.sqrt(s.entry ^ 2 + 2 * machine.accel * s.len))
  end
end

-- trapezoid or triangle profile
local function duration(s, v0, v1)
  local a, f = machine.accel, s.feed
  local d = (2 * f * f - v0 * v0 - v1 * v1) / (2 * a)
  if d <= s.len then
    return (2 * f - v0 - v1) / a + (s.len - d) / f
  end
  local top = math.sqrt((2 * a * s.len + v0 * v0 + v1 * v1) / 2)
  return (2 * top - v0 - v1) / a
end

local tool = Tool.new(6, 4, 210)
local time, length, segments = 0, 0, 0
for part = 1, PARTS do
  local w, h = 40 + (part * 7) % 23, 30 + (part * 5) % 17
  local path = interpret(pocket(10 + part % 5, 12, w, h, 6, 3.2 + (part % 4) * 0.4))
  plan(path)
  for i, s in ipairs(path) do
    local after = path[i + 1]
    local t = duration(s, s.entry, after and after.entry or 0)
    time = time + t
    length = length + s.len
    if s.cutting then tool:use(t, s.feed, 9000) end
  end
  segments = segments + #path
end
print(string.format("%d parts, %d segments, %.3f m of path", PARTS, segments, length / 1000))
print(string.format("machine time %.4f min, tool changes %d, wear %.6f", time / 60, tool.changes, tool.wear))
print(string.format("checksum %.6f", time + length + tool.wear * 1000))
