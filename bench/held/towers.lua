-- Towers of Hanoi with explicit disk objects: each pile is a singly linked
-- stack of disk tables, and every move pops a disk from one pile and pushes it
-- on another, checking that no disk is placed on a smaller one. Solves the
-- puzzle for 12 to 16 disks, N times.
-- Stresses: recursion, small table allocation, linked-list field updates.

local N = tonumber(arg and arg[1]) or 24

local Towers = {}
Towers.__index = Towers

function Towers.new()
  return setmetatable({ piles = { false, false, false }, moves = 0 }, Towers)
end

function Towers:push_disk(disk, pile)
  local top = self.piles[pile]
  if top and disk.size >= top.size then
    error("cannot put a big disk on a smaller one")
  end
  disk.next = top
  self.piles[pile] = disk
end

function Towers:pop_disk_from(pile)
  local top = self.piles[pile]
  if not top then
    error("attempting to remove a disk from an empty pile")
  end
  self.piles[pile] = top.next or false
  top.next = nil
  return top
end

function Towers:move_top_disk(from, to)
  self:push_disk(self:pop_disk_from(from), to)
  self.moves = self.moves + 1
end

function Towers:build(pile, disks)
  for size = disks, 1, -1 do
    self:push_disk({ size = size, next = nil }, pile)
  end
end

function Towers:move_disks(disks, from, to)
  if disks == 1 then
    self:move_top_disk(from, to)
  else
    local other = 6 - from - to
    self:move_disks(disks - 1, from, other)
    self:move_top_disk(from, to)
    self:move_disks(disks - 1, other, to)
  end
end

function Towers:pile_checksum(pile)
  local sum, depth, disk = 0, 0, self.piles[pile]
  while disk do
    depth = depth + 1
    sum = sum + disk.size * depth
    disk = disk.next
  end
  return sum, depth
end

local checksum = 0
for round = 1, N do
  for disks = 12, 16 do
    local towers = Towers.new()
    towers:build(1, disks)
    towers:move_disks(disks, 1, 3)
    local sum, depth = towers:pile_checksum(3)
    if towers.moves ~= 2 ^ disks - 1 or depth ~= disks or towers.piles[1] or towers.piles[2] then
      error("wrong result for " .. disks .. " disks")
    end
    checksum = checksum + towers.moves + sum * round
  end
end

print(string.format("towers %d", checksum))
