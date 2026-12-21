-- N-queens by backtracking: counts all solutions for boards of 4x4 to 10x10,
-- using boolean arrays for occupied columns and diagonals, N times, and checks
-- the known answers.
-- Stresses: recursion, boolean array reads and writes, tight loops.

local N = tonumber(arg and arg[1]) or 40

local KNOWN = { [4] = 2, [5] = 10, [6] = 4, [7] = 40, [8] = 92, [9] = 352,
                [10] = 724, [11] = 2680, [12] = 14200 }

local function count_solutions(n)
  local cols, diag1, diag2 = {}, {}, {}
  for i = 1, n do cols[i] = false end
  for i = 1, 2 * n do diag1[i] = false; diag2[i] = false end
  local placement = {}
  local first_solution_sum = 0
  local count = 0

  local function place(row)
    if row > n then
      count = count + 1
      if count == 1 then
        for r = 1, n do
          first_solution_sum = first_solution_sum + r * placement[r]
        end
      end
      return
    end
    for col = 1, n do
      local d1, d2 = row + col, row - col + n
      if not cols[col] and not diag1[d1] and not diag2[d2] then
        cols[col], diag1[d1], diag2[d2] = true, true, true
        placement[row] = col
        place(row + 1)
        cols[col], diag1[d1], diag2[d2] = false, false, false
      end
    end
  end

  place(1)
  return count, first_solution_sum
end

local checksum = 0
for round = 1, N do
  for n = 4, 10 do
    local count, first = count_solutions(n)
    if KNOWN[n] ~= count then
      error(string.format("wrong count for %d: %d", n, count))
    end
    checksum = checksum + count * n + first * round
  end
end

print(string.format("queens %d", checksum))
