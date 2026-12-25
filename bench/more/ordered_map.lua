--@ other small=600
-- An ordered map kept as an AVL tree. Keys come and go in random order, with
-- floor lookups and range scans in between, like the index of an order book.
-- The tree is compared with a plain table and a sorted list of its keys.

local OrderedMap = {}
OrderedMap.__index = OrderedMap

function OrderedMap.new()
  return setmetatable({ root = nil, size = 0 }, OrderedMap)
end

local function height(node)
  return node and node.height or 0
end

local function update(node)
  node.height = math.max(height(node.left), height(node.right)) + 1
end

local function rotateRight(node)
  local pivot = node.left
  node.left = pivot.right
  pivot.right = node
  update(node)
  update(pivot)
  return pivot
end

local function rotateLeft(node)
  local pivot = node.right
  node.right = pivot.left
  pivot.left = node
  update(node)
  update(pivot)
  return pivot
end

local function balance(node)
  local diff = height(node.left) - height(node.right)
  if diff > 1 then
    if height(node.left.left) < height(node.left.right) then
      node.left = rotateLeft(node.left)
    end
    return rotateRight(node)
  elseif diff < -1 then
    if height(node.right.right) < height(node.right.left) then
      node.right = rotateRight(node.right)
    end
    return rotateLeft(node)
  end
  update(node)
  return node
end

function OrderedMap:set(key, value)
  local function insert(node)
    if not node then
      self.size = self.size + 1
      return { key = key, value = value, height = 1 }
    end
    if key < node.key then
      node.left = insert(node.left)
    elseif key > node.key then
      node.right = insert(node.right)
    else
      node.value = value
      return node
    end
    return balance(node)
  end
  self.root = insert(self.root)
end

function OrderedMap:get(key)
  local node = self.root
  while node do
    if key == node.key then return node.value end
    node = key < node.key and node.left or node.right
  end
  return nil
end

local function removeMin(node)
  if not node.left then return node.right, node end
  local min
  node.left, min = removeMin(node.left)
  return balance(node), min
end

local function removeKey(node, key)
  if not node then return nil, false end
  local removed
  if key < node.key then
    node.left, removed = removeKey(node.left, key)
  elseif key > node.key then
    node.right, removed = removeKey(node.right, key)
  else
    if not node.left then return node.right, true end
    if not node.right then return node.left, true end
    local rest, successor = removeMin(node.right)
    successor.left, successor.right = node.left, rest
    return balance(successor), true
  end
  return balance(node), removed
end

function OrderedMap:remove(key)
  local removed
  self.root, removed = removeKey(self.root, key)
  if removed then self.size = self.size - 1 end
  return removed
end

-- Largest key that is not above `key`.
function OrderedMap:floor(key)
  local node, best = self.root, nil
  while node do
    if node.key <= key then
      best, node = node, node.right
    else
      node = node.left
    end
  end
  if best then return best.key, best.value end
end

-- Iterates over lo <= key <= hi in order.
function OrderedMap:range(lo, hi)
  local stack = {}
  local function descend(node)
    while node do
      if node.key >= lo then
        stack[#stack + 1] = node
        node = node.left
      else
        node = node.right
      end
    end
  end
  descend(self.root)
  return function()
    local node = table.remove(stack)
    if not node or node.key > hi then return nil end
    descend(node.right)
    return node.key, node.value
  end
end

local function check(node, lo, hi)
  if not node then return 0 end
  if (lo and node.key <= lo) or (hi and node.key >= hi) then error("order broken") end
  local l, r = check(node.left, lo, node.key), check(node.right, node.key, hi)
  if math.abs(l - r) > 1 then error("tree out of balance") end
  return math.max(l, r) + 1
end

local n = tonumber(arg and arg[1]) or 70000
local seed = 42
local function random(limit)
  seed = seed * 16807 % 2147483647
  return seed % limit + 1
end

local map, plain = OrderedMap.new(), {}
local span = n * 4
local scanned, floors, removed = 0, 0, 0

for i = 1, n do
  local key = random(span)
  map:set(key, i)
  plain[key] = i
  if i % 3 == 0 then
    local victim = map:floor(random(span))
    if victim then
      if not map:remove(victim) then error("floor returned a missing key") end
      plain[victim] = nil
      removed = removed + 1
    end
  end
  if map:get(key) ~= plain[key] then error("lookup differs") end
  local key2, value = map:floor(random(span))
  if key2 then floors = (floors * 7 + key2 + value) % 1000003 end
  if i % 20 == 0 then
    local lo = random(span)
    for k, v in map:range(lo, lo + 200) do
      scanned = (scanned * 31 + k * 3 + v) % 1000003
    end
  end
end

local keys = {}
for key in pairs(plain) do keys[#keys + 1] = key end
table.sort(keys)
local at = 0
for key, value in map:range(1, span) do
  at = at + 1
  if keys[at] ~= key or plain[key] ~= value then error("contents differ") end
end
if at ~= #keys or at ~= map.size then error("wrong size") end

print(string.format("size %d, removed %d, height %d", map.size, removed, check(map.root)))
print(string.format("floors %d, ranges %d", floors, scanned))
