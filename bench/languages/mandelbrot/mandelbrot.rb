def mandelbrot(n)
  $stdout.binmode
  $stdout.write("P4\n#{n} #{n}\n")
  n.times do |y|
    ci = 2.0 * y / n - 1.0
    row = "".b
    bits = 0
    used = 0
    n.times do |x|
      cr = 2.0 * x / n - 1.5
      zr = zi = tr = ti = 0.0
      i = 0
      while i < 50 && tr + ti <= 4.0
        zi = 2.0 * zr * zi + ci
        zr = tr - ti + cr
        tr = zr * zr
        ti = zi * zi
        i += 1
      end
      bits = bits * 2 + (tr + ti <= 4.0 ? 1 : 0)
      used += 1
      if used == 8
        row << bits
        bits = 0
        used = 0
      end
    end
    if used > 0
      while used < 8
        bits *= 2
        used += 1
      end
      row << bits
    end
    $stdout.write(row)
  end
end

mandelbrot(ARGV[0].to_i)
