const { writeSync } = require("fs");

const IM = 139968, IA = 3877, IC = 29573;
const WIDTH = 60;

// Node.js has no buffered standard output, so this stands for C's stdio buffer.
let buffer = "";
function flush() {
  const bytes = Buffer.from(buffer, "latin1");
  let at = 0;
  while (at < bytes.length) at += writeSync(1, bytes, at);
  buffer = "";
}
function write(s) {
  buffer += s;
  if (buffer.length >= 4096) flush();
}

let seed = 42;
function random(max) {
  seed = (seed * IA + IC) % IM;
  return max * seed / IM;
}

const alu =
  "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG" +
  "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA" +
  "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT" +
  "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA" +
  "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG" +
  "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC" +
  "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

const iub = [
  { c: "a", p: 0.27 }, { c: "c", p: 0.12 }, { c: "g", p: 0.12 }, { c: "t", p: 0.27 }, { c: "B", p: 0.02 },
  { c: "D", p: 0.02 }, { c: "H", p: 0.02 }, { c: "K", p: 0.02 }, { c: "M", p: 0.02 }, { c: "N", p: 0.02 },
  { c: "R", p: 0.02 }, { c: "S", p: 0.02 }, { c: "V", p: 0.02 }, { c: "W", p: 0.02 }, { c: "Y", p: 0.02 },
];

const homoSapiens = [
  { c: "a", p: 0.3029549426680 }, { c: "c", p: 0.1979883004921 },
  { c: "g", p: 0.1975473066391 }, { c: "t", p: 0.3015094502008 },
];

function makeCumulative(table) {
  let p = 0;
  for (let i = 0; i < table.length; i++) {
    p += table[i].p;
    table[i].p = p;
  }
}

function selectRandom(table) {
  const r = random(1.0);
  let i = 0;
  while (r >= table[i].p) i++;
  return table[i].c;
}

function repeatFasta(header, s, n) {
  write(`>${header}\n`);
  const size = s.length;
  let at = 0;
  while (n > 0) {
    const m = Math.min(n, WIDTH);
    let line = "";
    for (let i = 0; i < m; i++) {
      line += s[at];
      at++;
      if (at === size) at = 0;
    }
    write(line + "\n");
    n -= m;
  }
}

function randomFasta(header, table, n) {
  write(`>${header}\n`);
  while (n > 0) {
    const m = Math.min(n, WIDTH);
    let line = "";
    for (let i = 0; i < m; i++) line += selectRandom(table);
    write(line + "\n");
    n -= m;
  }
}

const n = Number(process.argv[2]);
makeCumulative(iub);
makeCumulative(homoSapiens);
repeatFasta("ONE Homo sapiens alu", alu, n * 2);
randomFasta("TWO IUB ambiguity codes", iub, n * 3);
randomFasta("THREE Homo sapiens frequency", homoSapiens, n * 5);
flush();
