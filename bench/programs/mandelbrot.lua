--@ numeric small=60
-- Mandelbrot set escape-time over an N x N grid.
-- Stresses: pure floating-point loops (no allocation, no I/O).
-- The result is the total number of iterations over all points plus the
-- number of points that never escaped.

local function mandelbrot(N, max_iter)
  local total, inside = 0, 0
  local scale = 2.0 / N
  for y = 0, N - 1 do
    local ci = y * scale - 1.0
    for x = 0, N - 1 do
      local cr = x * scale - 1.5
      local zr, zi = 0.0, 0.0
      local zr2, zi2 = 0.0, 0.0
      local iter = 0
      while iter < max_iter and zr2 + zi2 <= 4.0 do
        zi = 2.0 * zr * zi + ci
        zr = zr2 - zi2 + cr
        zr2 = zr * zr
        zi2 = zi * zi
        iter = iter + 1
      end
      if iter == max_iter then
        inside = inside + 1
      end
      total = total + iter
    end
  end
  return total, inside
end

local N = tonumber(arg and arg[1]) or 950
local total, inside = mandelbrot(N, 100)
print(string.format("mandelbrot %d %d", total, inside))
