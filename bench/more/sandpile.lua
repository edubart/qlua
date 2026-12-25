--@ numeric small=1000
-- Abelian sandpile: drop N grains on the centre of a grid and topple until
-- stable. Toppling many times at once, the result keeps the square's symmetry.
local grains = tonumber(arg and arg[1]) or 9000

local Pile = {}
Pile.__index = Pile

function Pile.new(radius)
  local width = 2 * radius + 3  -- one sink cell on each side
  local cells, queued = {}, {}
  for i = 1, width * width do
    cells[i] = 0
    queued[i] = false
  end
  return setmetatable({ width = width, radius = radius, cells = cells, queued = queued,
                        topples = 0, lost = 0 }, Pile)
end

function Pile:index(x, y)
  return (y + self.radius + 1) * self.width + x + self.radius + 2
end

function Pile:isSink(i)
  local w = self.width
  local col = (i - 1) % w
  return col == 0 or col == w - 1 or i <= w or i > w * (w - 1)
end

function Pile:drop(x, y, amount)
  local cells, queued, w = self.cells, self.queued, self.width
  local start = self:index(x, y)
  cells[start] = cells[start] + amount
  local stack, top = { start }, 1
  queued[start] = true
  local offsets = { -1, 1, -w, w }
  while top > 0 do
    local i = stack[top]
    top = top - 1
    queued[i] = false
    local height = cells[i]
    if height >= 4 then
      local share = math.floor(height / 4)
      cells[i] = height % 4
      self.topples = self.topples + share
      for d = 1, 4 do
        local j = i + offsets[d]
        if self:isSink(j) then
          self.lost = self.lost + share
        else
          local h = cells[j] + share
          cells[j] = h
          if h >= 4 and not queued[j] then
            queued[j] = true
            top = top + 1
            stack[top] = j
          end
        end
      end
    end
  end
end

local radius = math.floor(math.sqrt(grains) * 0.45) + 2
local pile = Pile.new(radius)
-- two instalments: by the abelian property the order does not matter
pile:drop(0, 0, math.floor(grains / 3))
pile:drop(0, 0, grains - math.floor(grains / 3))

local histogram = { [0] = 0, 0, 0, 0 }
local total, reach, checksum = 0, 0, 0
for y = -radius, radius do
  for x = -radius, radius do
    local h = pile.cells[pile:index(x, y)]
    if h ~= pile.cells[pile:index(y, x)] or h ~= pile.cells[pile:index(-x, y)] then
      error("symmetry broken")
    end
    histogram[h] = histogram[h] + 1
    total = total + h
    if h > 0 then reach = math.max(reach, math.abs(x), math.abs(y)) end
    checksum = (checksum * 5 + h) % 999999937
  end
end
if total + pile.lost ~= grains then error("grains not conserved") end

print(string.format("grains %d topples %d lost %d reach %d", grains, pile.topples, pile.lost, reach))
print(string.format("heights 0:%d 1:%d 2:%d 3:%d checksum %d",
  histogram[0], histogram[1], histogram[2], histogram[3], checksum))
