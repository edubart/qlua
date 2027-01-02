const { writeSync } = require("fs");

function write(bytes) {
  let at = 0;
  while (at < bytes.length) at += writeSync(1, bytes, at);
}

function mandelbrot(n) {
  write(Buffer.from(`P4\n${n} ${n}\n`));
  const row = Buffer.alloc((n + 7) >> 3);
  for (let y = 0; y < n; y++) {
    const ci = 2.0 * y / n - 1.0;
    let size = 0, bits = 0, used = 0;
    for (let x = 0; x < n; x++) {
      const cr = 2.0 * x / n - 1.5;
      let zr = 0, zi = 0, tr = 0, ti = 0;
      let i = 0;
      while (i < 50 && tr + ti <= 4.0) {
        zi = 2.0 * zr * zi + ci;
        zr = tr - ti + cr;
        tr = zr * zr;
        ti = zi * zi;
        i++;
      }
      bits = bits * 2 + (tr + ti <= 4.0 ? 1 : 0);
      used++;
      if (used === 8) {
        row[size++] = bits;
        bits = 0;
        used = 0;
      }
    }
    if (used > 0) {
      while (used < 8) {
        bits *= 2;
        used++;
      }
      row[size++] = bits;
    }
    write(row);
  }
}

mandelbrot(Number(process.argv[2]));
