--@ other small=1
-- Sudoku by constraint propagation and search, after Peter Norvig's essay.
-- The candidates of a square are a string of digits. The puzzles are disguised
-- copies of four known ones (digits renamed, rows, columns and bands shuffled),
-- so the solution of each must be the disguised solution of the original.

local n = tonumber(arg and arg[1]) or 90

local originals = {
  "53..7....6..195....98....6.8...6...34..8.3..17...2...6.6....28....419..5....8..79",
  "..3.2.6..9..3.5..1..18.64....81.29..7.......8..67.82....26.95..8..2.3..9..5.1.3..",
  "4.....8.5.3..........7......2.....6.....8.4......1.......6.3.7.5..2.....1.4......",
  "..53.....8......2..7..1.5..4....53...1..7...6..32...8..6.5....9..4....3......97..",
}

local units, peers = {}, {}   -- by square 1..81

do
  local all = {}
  for i = 0, 8 do
    local row, col, box = {}, {}, {}
    for j = 0, 8 do
      row[#row + 1] = i * 9 + j + 1
      col[#col + 1] = j * 9 + i + 1
      box[#box + 1] = (math.floor(i / 3) * 3 + math.floor(j / 3)) * 9 + i % 3 * 3 + j % 3 + 1
    end
    all[#all + 1] = row
    all[#all + 1] = col
    all[#all + 1] = box
  end
  for s = 1, 81 do
    units[s], peers[s] = {}, {}
    local seen = { [s] = true }
    for _, unit in ipairs(all) do
      local member = false
      for _, t in ipairs(unit) do member = member or t == s end
      if member then
        table.insert(units[s], unit)
        for _, t in ipairs(unit) do
          if not seen[t] then
            seen[t] = true
            table.insert(peers[s], t)
          end
        end
      end
    end
  end
end

local assign

-- Both return false when a contradiction shows up.
local function eliminate(values, s, digit)
  local candidates = values[s]
  if not candidates:find(digit, 1, true) then return true end
  candidates = candidates:gsub(digit, "")
  values[s] = candidates
  if candidates == "" then return false end
  if #candidates == 1 then
    for _, peer in ipairs(peers[s]) do
      if not eliminate(values, peer, candidates) then return false end
    end
  end
  for _, unit in ipairs(units[s]) do
    local place, count = nil, 0
    for _, t in ipairs(unit) do
      if values[t]:find(digit, 1, true) then
        place, count = t, count + 1
      end
    end
    if count == 0 then return false end
    if count == 1 and not assign(values, place, digit) then return false end
  end
  return true
end

function assign(values, s, digit)
  for other in values[s]:gmatch("%d") do
    if other ~= digit and not eliminate(values, s, other) then return false end
  end
  return true
end

local guesses = 0

local function search(values)
  local best, fewest = nil, 10
  for s = 1, 81 do
    local count = #values[s]
    if count > 1 and count < fewest then best, fewest = s, count end
  end
  if not best then return values end
  for digit in values[best]:gmatch("%d") do
    guesses = guesses + 1
    local copy = {}
    for s = 1, 81 do copy[s] = values[s] end
    local solved = assign(copy, best, digit) and search(copy)
    if solved then return solved end
  end
  return false
end

local function solve(puzzle)
  local values = {}
  for s = 1, 81 do values[s] = "123456789" end
  for s = 1, 81 do
    local c = puzzle:sub(s, s)
    if c ~= "." and not assign(values, s, c) then error("puzzle has a contradiction") end
  end
  local solved = search(values)
  if not solved then error("puzzle without a solution") end
  return table.concat(solved)
end

local seed = 1979
local function shuffled(count)
  local list = {}
  for i = 1, count do list[i] = i end
  for i = count, 2, -1 do
    seed = seed * 16807 % 2147483647
    local j = seed % i + 1
    list[i], list[j] = list[j], list[i]
  end
  return list
end

local function line_order()
  local order = {}
  for _, band in ipairs(shuffled(3)) do
    for _, line in ipairs(shuffled(3)) do
      order[#order + 1] = (band - 1) * 3 + line
    end
  end
  return order
end

local function disguise()
  local rows, columns, digits = line_order(), line_order(), shuffled(9)
  return function(grid)
    local out = {}
    for _, r in ipairs(rows) do
      for _, c in ipairs(columns) do
        local ch = grid:sub((r - 1) * 9 + c, (r - 1) * 9 + c)
        out[#out + 1] = ch == "." and ch or tostring(digits[tonumber(ch)])
      end
    end
    return table.concat(out)
  end
end

local solutions, hash = {}, 0
for i = 1, n do
  local which = (i - 1) % #originals + 1
  solutions[which] = solutions[which] or solve(originals[which])
  local change = disguise()
  local answer = solve(change(originals[which]))
  if answer ~= change(solutions[which]) then error("wrong solution of puzzle " .. i) end
  hash = (hash * 31 + tonumber(answer:sub(1, 9)) + tonumber(answer:sub(-9))) % 1000000007
end

print(solutions[1])
print(string.format("%d puzzles, %d guesses, hash %d", n, guesses, hash))
