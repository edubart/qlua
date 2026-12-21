-- A red-black tree (after Cormen et al., with a shared sentinel leaf) keyed by
-- integers: inserts pseudo-random keys, looks keys up, deletes half of them,
-- validates the red-black invariants and walks the tree in order.
-- Stresses: pointer chasing through small tables, field reads and writes,
-- branchy code, recursion.

local N = tonumber(arg and arg[1]) or 12

local RBTree = {}
RBTree.__index = RBTree

function RBTree.new()
  local nil_node = { red = false }
  nil_node.left, nil_node.right, nil_node.parent = nil_node, nil_node, nil_node
  return setmetatable({ nil_node = nil_node, root = nil_node, size = 0 }, RBTree)
end

function RBTree:find(key)
  local node, NIL = self.root, self.nil_node
  while node ~= NIL do
    local k = node.key
    if key < k then
      node = node.left
    elseif key > k then
      node = node.right
    else
      return node
    end
  end
  return nil
end

function RBTree:get(key)
  local node = self:find(key)
  return node and node.value
end

function RBTree:rotate_left(x)
  local y = x.right
  x.right = y.left
  if y.left ~= self.nil_node then
    y.left.parent = x
  end
  y.parent = x.parent
  if x.parent == self.nil_node then
    self.root = y
  elseif x == x.parent.left then
    x.parent.left = y
  else
    x.parent.right = y
  end
  y.left = x
  x.parent = y
end

function RBTree:rotate_right(x)
  local y = x.left
  x.left = y.right
  if y.right ~= self.nil_node then
    y.right.parent = x
  end
  y.parent = x.parent
  if x.parent == self.nil_node then
    self.root = y
  elseif x == x.parent.right then
    x.parent.right = y
  else
    x.parent.left = y
  end
  y.right = x
  x.parent = y
end

-- Inserts key or replaces its value; returns true if the key is new.
function RBTree:insert(key, value)
  local NIL = self.nil_node
  local parent, node = NIL, self.root
  while node ~= NIL do
    parent = node
    if key < node.key then
      node = node.left
    elseif key > node.key then
      node = node.right
    else
      node.value = value
      return false
    end
  end
  local z = { key = key, value = value, left = NIL, right = NIL, parent = parent, red = true }
  if parent == NIL then
    self.root = z
  elseif key < parent.key then
    parent.left = z
  else
    parent.right = z
  end
  self.size = self.size + 1

  -- restore the invariants
  while z.parent.red do
    local p = z.parent
    local g = p.parent
    if p == g.left then
      local uncle = g.right
      if uncle.red then
        p.red, uncle.red, g.red = false, false, true
        z = g
      else
        if z == p.right then
          z = p
          self:rotate_left(z)
          p = z.parent
        end
        p.red, g.red = false, true
        self:rotate_right(g)
      end
    else
      local uncle = g.left
      if uncle.red then
        p.red, uncle.red, g.red = false, false, true
        z = g
      else
        if z == p.left then
          z = p
          self:rotate_right(z)
          p = z.parent
        end
        p.red, g.red = false, true
        self:rotate_left(g)
      end
    end
  end
  self.root.red = false
  return true
end

function RBTree:transplant(u, v)
  if u.parent == self.nil_node then
    self.root = v
  elseif u == u.parent.left then
    u.parent.left = v
  else
    u.parent.right = v
  end
  v.parent = u.parent
end

function RBTree:minimum(node)
  while node.left ~= self.nil_node do
    node = node.left
  end
  return node
end

function RBTree:delete_fixup(x)
  while x ~= self.root and not x.red do
    local p = x.parent
    if x == p.left then
      local w = p.right
      if w.red then
        w.red, p.red = false, true
        self:rotate_left(p)
        w = p.right
      end
      if not w.left.red and not w.right.red then
        w.red = true
        x = p
      else
        if not w.right.red then
          w.left.red, w.red = false, true
          self:rotate_right(w)
          w = p.right
        end
        w.red, p.red, w.right.red = p.red, false, false
        self:rotate_left(p)
        x = self.root
      end
    else
      local w = p.left
      if w.red then
        w.red, p.red = false, true
        self:rotate_right(p)
        w = p.left
      end
      if not w.right.red and not w.left.red then
        w.red = true
        x = p
      else
        if not w.left.red then
          w.right.red, w.red = false, true
          self:rotate_left(w)
          w = p.left
        end
        w.red, p.red, w.left.red = p.red, false, false
        self:rotate_right(p)
        x = self.root
      end
    end
  end
  x.red = false
end

-- Removes key; returns true if it was present.
function RBTree:delete(key)
  local z = self:find(key)
  if not z then
    return false
  end
  local NIL = self.nil_node
  local y, x = z, nil
  local y_was_red = y.red
  if z.left == NIL then
    x = z.right
    self:transplant(z, z.right)
  elseif z.right == NIL then
    x = z.left
    self:transplant(z, z.left)
  else
    y = self:minimum(z.right)
    y_was_red = y.red
    x = y.right
    if y.parent == z then
      x.parent = y
    else
      self:transplant(y, y.right)
      y.right = z.right
      y.right.parent = y
    end
    self:transplant(z, y)
    y.left = z.left
    y.left.parent = y
    y.red = z.red
  end
  if not y_was_red then
    self:delete_fixup(x)
  end
  self.size = self.size - 1
  return true
end

-- Calls f(key, value) for every entry in increasing key order.
function RBTree:walk(f)
  local NIL = self.nil_node
  local function visit(node)
    if node ~= NIL then
      visit(node.left)
      f(node.key, node.value)
      visit(node.right)
    end
  end
  visit(self.root)
end

-- Checks the red-black properties; returns the black height.
function RBTree:check()
  local NIL = self.nil_node
  if self.root.red then error("red root") end
  local function check(node, lo, hi)
    if node == NIL then
      return 1
    end
    if (lo and node.key <= lo) or (hi and node.key >= hi) then
      error("keys out of order")
    end
    if node.red and (node.left.red or node.right.red) then
      error("red node with a red child")
    end
    local lh = check(node.left, lo, node.key)
    local rh = check(node.right, node.key, hi)
    if lh ~= rh then
      error("unequal black heights")
    end
    return lh + (node.red and 0 or 1)
  end
  return check(self.root, nil, nil)
end

---------------------------------------------------------------- main

local seed = 42
local function random(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local KEYS = 20000
local checksum = 0

for round = 1, N do
  local tree = RBTree.new()
  local keys = {}
  for i = 1, KEYS do
    local k = random(KEYS * 4)
    keys[i] = k
    tree:insert(k, i)
  end
  local height = tree:check()

  -- lookups: half hits, half (mostly) misses
  local hits = 0
  for i = 1, KEYS do
    if tree:get(keys[i]) then hits = hits + 1 end
    if tree:get(random(KEYS * 4) + KEYS * 4) then hits = hits + 1 end
  end
  if hits ~= KEYS then error("lookup failed") end

  -- delete every other inserted key (some are duplicates, already gone)
  local deleted = 0
  for i = 1, KEYS, 2 do
    if tree:delete(keys[i]) then deleted = deleted + 1 end
  end
  local height2 = tree:check()

  local count, prev, sum = 0, -1, 0
  tree:walk(function(k, v)
    if k <= prev then error("walk out of order") end
    prev = k
    count = count + 1
    sum = (sum + k * (count % 7 + 1) + v) % 1000000007
  end)
  if count ~= tree.size then error("size mismatch") end

  checksum = (checksum + sum + count * round + deleted + height * 100 + height2) % 1000000007
end

print(string.format("rbtree %d", checksum))
