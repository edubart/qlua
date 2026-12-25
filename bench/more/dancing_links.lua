--@ other small=1
-- Knuth's dancing links (Algorithm X) for exact cover, on circular lists that
-- run in four directions. Used to tile rectangles with the twelve pentominoes,
-- to place queens and to find Langford pairings.

local limit = tonumber(arg and arg[1]) or 24

local function new_problem()
  local root = { name = "root" }
  root.left, root.right = root, root
  return { root = root, columns = {}, updates = 0 }
end

-- Primary columns must be covered; secondary ones at most once.
local function add_column(problem, name, secondary)
  local column = { name = name, size = 0 }
  column.up, column.down = column, column
  if secondary then
    column.left, column.right = column, column
  else
    local root = problem.root
    column.left, column.right = root.left, root
    root.left.right = column
    root.left = column
  end
  problem.columns[name] = column
end

local function add_row(problem, label, ...)
  local first
  for _, name in ipairs({ ... }) do
    local column = problem.columns[name]
    local cell = { column = column, row = label, up = column.up, down = column }
    column.up.down = cell
    column.up = cell
    column.size = column.size + 1
    if first then
      cell.left, cell.right = first.left, first
      first.left.right = cell
      first.left = cell
    else
      cell.left, cell.right = cell, cell
      first = cell
    end
  end
end

local function cover(problem, column)
  column.right.left = column.left
  column.left.right = column.right
  local row = column.down
  while row ~= column do
    local cell = row.right
    while cell ~= row do
      cell.down.up = cell.up
      cell.up.down = cell.down
      cell.column.size = cell.column.size - 1
      problem.updates = problem.updates + 1
      cell = cell.right
    end
    row = row.down
  end
end

local function uncover(column)
  local row = column.up
  while row ~= column do
    local cell = row.left
    while cell ~= row do
      cell.column.size = cell.column.size + 1
      cell.down.up = cell
      cell.up.down = cell
      cell = cell.left
    end
    row = row.up
  end
  column.right.left = column
  column.left.right = column
end

-- Calls visit(rows) for each solution until it returns true.
local function solve(problem, visit)
  local root, chosen = problem.root, {}
  local function search(depth)
    if root.right == root then return visit(chosen, depth - 1) end
    local best, column = root.right, root.right.right
    while column ~= root do
      if column.size < best.size then best = column end
      column = column.right
    end
    if best.size == 0 then return false end
    cover(problem, best)
    local stop = false
    local row = best.down
    while row ~= best and not stop do
      chosen[depth] = row.row
      local cell = row.right
      while cell ~= row do
        cover(problem, cell.column)
        cell = cell.right
      end
      stop = search(depth + 1)
      cell = row.left
      while cell ~= row do
        uncover(cell.column)
        cell = cell.left
      end
      row = row.down
    end
    uncover(best)
    return stop
  end
  search(1)
end

-- Pentominoes -----------------------------------------------------------------

local shapes = {
  F = ".XX/XX./.X.", I = "XXXXX", L = "X./X./X./XX", N = ".X/.X/XX/X.", P = "XX/XX/X.",
  T = "XXX/.X./.X.", U = "X.X/XXX", V = "X../X../XXX", W = "X../XX./.XX", X = ".X./XXX/.X.",
  Y = ".X/XX/.X/.X", Z = "XX./.X./.XX",
}
local names = { "F", "I", "L", "N", "P", "T", "U", "V", "W", "X", "Y", "Z" }

local function orientations(picture)
  local squares, r = {}, 0
  for line in picture:gmatch("[^/]+") do
    for c = 1, #line do
      if line:sub(c, c) == "X" then squares[#squares + 1] = { r, c - 1 } end
    end
    r = r + 1
  end
  local seen, list = {}, {}
  for turn = 1, 8 do
    local low_r, low_c = math.huge, math.huge
    for i, s in ipairs(squares) do
      squares[i] = { s[2], -s[1] }                                   -- a quarter turn
      if turn == 5 then squares[i][1] = -squares[i][1] end           -- and a mirror image
      low_r, low_c = math.min(low_r, squares[i][1]), math.min(low_c, squares[i][2])
    end
    for _, s in ipairs(squares) do s[1], s[2] = s[1] - low_r, s[2] - low_c end
    table.sort(squares, function(a, b)
      if a[1] ~= b[1] then return a[1] < b[1] end
      return a[2] < b[2]
    end)
    local copy, key = {}, {}
    for i, s in ipairs(squares) do
      copy[i] = { s[1], s[2] }
      key[i] = string.format("%d%d", s[1], s[2])
    end
    key = table.concat(key, " ")
    if not seen[key] then
      seen[key] = true
      list[#list + 1] = copy
    end
  end
  return list
end

local function tile(rows, columns, maximum)
  local problem = new_problem()
  local function square(r, c) return string.format("%d,%d", r, c) end
  for _, name in ipairs(names) do add_column(problem, name, rows * columns < 60) end
  for r = 0, rows - 1 do
    for c = 0, columns - 1 do add_column(problem, square(r, c)) end
  end
  for _, name in ipairs(names) do
    for _, form in ipairs(orientations(shapes[name])) do
      for r = 0, rows - 1 do
        for c = 0, columns - 1 do
          local places, fits = {}, true
          for i, s in ipairs(form) do
            fits = fits and r + s[1] < rows and c + s[2] < columns
            places[i] = square(r + s[1], c + s[2])
          end
          if fits then
            add_row(problem, { name = name, places = places }, name, (table.unpack or unpack)(places))
          end
        end
      end
    end
  end
  local count, last = 0, nil
  solve(problem, function(chosen, size)
    local board, used = {}, 0
    for i = 1, size do
      for _, place in ipairs(chosen[i].places) do
        if board[place] then error("pieces overlap") end
        board[place] = chosen[i].name
        used = used + 1
      end
    end
    if used ~= rows * columns then error("board not full") end
    count, last = count + 1, board
    return count == maximum
  end)
  local picture = {}
  for r = 0, rows - 1 do
    local line = {}
    for c = 0, columns - 1 do line[#line + 1] = last[square(r, c)] end
    picture[#picture + 1] = table.concat(line)
  end
  return count, picture, problem.updates
end

local function queens(n)
  local problem = new_problem()
  for i = 1, n do add_column(problem, "r" .. i) add_column(problem, "f" .. i) end
  for d = 2, 2 * n do add_column(problem, "a" .. d, true) add_column(problem, "b" .. d, true) end
  for r = 1, n do
    for f = 1, n do
      add_row(problem, f, "r" .. r, "f" .. f, "a" .. (r + f), "b" .. (r - f + n + 1))
    end
  end
  local count = 0
  solve(problem, function() count = count + 1 end)
  return count, problem.updates
end

-- 1..n twice each in a row, with k numbers between the two k's.
local function langford(n)
  local problem = new_problem()
  for k = 1, n do add_column(problem, "k" .. k) end
  for s = 1, 2 * n do add_column(problem, "s" .. s) end
  for k = 1, n do
    for s = 1, 2 * n - k - 1 do add_row(problem, s, "k" .. k, "s" .. s, "s" .. (s + k + 1)) end
  end
  local count = 0
  solve(problem, function() count = count + 1 end)
  return count / 2, problem.updates
end

local height, width = 6, 10
if limit < 5 then height, width = 5, 5 end      -- five of the pieces, for a short run
local count, picture, updates = tile(height, width, limit)
print(string.format("%dx%d: %d tilings, %d updates", height, width, count, updates))
print(table.concat(picture, "\n"))
local size = math.min(8, 4 + math.floor(limit / 5))
local q, queen_updates = queens(size)
local known = { [4] = 2, [5] = 10, [6] = 4, [7] = 40, [8] = 92 }
if q ~= known[size] then error("wrong number of queens") end
local pairings, langford_updates = langford(size - 1)
if pairings ~= ({ [3] = 1, [4] = 1, [5] = 0, [6] = 0, [7] = 26 })[size - 1] then error("wrong pairings") end
print(string.format("queens(%d) = %d, %d updates; langford(%d) = %d, %d updates",
  size, q, queen_updates, size - 1, pairings, langford_updates))
