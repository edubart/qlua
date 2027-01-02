const readline = require("readline");

function countAll(seq, k) {
  const counts = new Map();
  for (let i = 0; i <= seq.length - k; i++) {
    const key = seq.substring(i, i + k);
    counts.set(key, (counts.get(key) || 0) + 1);
  }
  return counts;
}

function writeFrequencies(seq, k) {
  const entries = [...countAll(seq, k)];
  entries.sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
  for (const [key, count] of entries) {
    console.log(`${key} ${(count * 100.0 / (seq.length - k + 1)).toFixed(3)}`);
  }
  console.log("");
}

function writeCount(seq, fragment) {
  const counts = countAll(seq, fragment.length);
  console.log(`${counts.get(fragment) || 0}\t${fragment}`);
}

async function readSequence() {
  const lines = [];
  let reading = false;
  for await (const line of readline.createInterface({ input: process.stdin })) {
    if (reading) {
      if (line[0] === ">") break;
      lines.push(line);
    } else if (line.startsWith(">THREE")) {
      reading = true;
    }
  }
  return lines.join("").toUpperCase();
}

async function main() {
  const seq = await readSequence();
  writeFrequencies(seq, 1);
  writeFrequencies(seq, 2);
  for (const fragment of ["GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"]) {
    writeCount(seq, fragment);
  }
}

main();
