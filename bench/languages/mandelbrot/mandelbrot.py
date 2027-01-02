import sys


def mandelbrot(n):
    write = sys.stdout.buffer.write
    write(b"P4\n%d %d\n" % (n, n))
    for y in range(n):
        ci = 2.0 * y / n - 1.0
        row = bytearray()
        bits = 0
        used = 0
        for x in range(n):
            cr = 2.0 * x / n - 1.5
            zr = zi = tr = ti = 0.0
            i = 0
            while i < 50 and tr + ti <= 4.0:
                zi = 2.0 * zr * zi + ci
                zr = tr - ti + cr
                tr = zr * zr
                ti = zi * zi
                i += 1
            bits = bits * 2 + (1 if tr + ti <= 4.0 else 0)
            used += 1
            if used == 8:
                row.append(bits)
                bits = 0
                used = 0
        if used > 0:
            while used < 8:
                bits *= 2
                used += 1
            row.append(bits)
        write(row)


mandelbrot(int(sys.argv[1]))
