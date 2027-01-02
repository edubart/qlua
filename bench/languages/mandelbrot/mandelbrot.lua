local write, char, concat = io.write, string.char, table.concat

local function mandelbrot(n)
  write("P4\n", n, " ", n, "\n")
  for y = 0, n - 1 do
    local ci = 2.0 * y / n - 1.0
    local row = {}
    local bits, used = 0, 0
    for x = 0, n - 1 do
      local cr = 2.0 * x / n - 1.5
      local zr, zi, tr, ti = 0.0, 0.0, 0.0, 0.0
      local i = 0
      while i < 50 and tr + ti <= 4.0 do
        zi = 2.0 * zr * zi + ci
        zr = tr - ti + cr
        tr = zr * zr
        ti = zi * zi
        i = i + 1
      end
      bits = bits * 2
      if tr + ti <= 4.0 then bits = bits + 1 end
      used = used + 1
      if used == 8 then
        row[#row + 1] = char(bits)
        bits, used = 0, 0
      end
    end
    if used > 0 then
      while used < 8 do
        bits = bits * 2
        used = used + 1
      end
      row[#row + 1] = char(bits)
    end
    write(concat(row))
  end
end

mandelbrot(tonumber(arg[1]))
