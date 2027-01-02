function A(i, j) {
  return 1.0 / ((i + j) * (i + j + 1) / 2 + i + 1);
}

function Av(x, y, n) {
  for (let i = 0; i < n; i++) {
    let a = 0;
    for (let j = 0; j < n; j++) a += x[j] * A(i, j);
    y[i] = a;
  }
}

function Atv(x, y, n) {
  for (let i = 0; i < n; i++) {
    let a = 0;
    for (let j = 0; j < n; j++) a += x[j] * A(j, i);
    y[i] = a;
  }
}

function AtAv(x, y, t, n) {
  Av(x, t, n);
  Atv(t, y, n);
}

const n = Number(process.argv[2]);
const u = [], v = [], t = [];
for (let i = 0; i < n; i++) {
  u.push(1);
  v.push(0);
  t.push(0);
}
for (let i = 0; i < 10; i++) {
  AtAv(u, v, t, n);
  AtAv(v, u, t, n);
}
let vBv = 0, vv = 0;
for (let i = 0; i < n; i++) {
  vBv += u[i] * v[i];
  vv += v[i] * v[i];
}
console.log(Math.sqrt(vBv / vv).toFixed(9));
