function sieve(m) {
  const flags = new Array(m + 1).fill(true);
  let count = 0;
  for (let i = 2; i <= m; i++) {
    if (flags[i]) {
      for (let j = i + i; j <= m; j += i) flags[j] = false;
      count++;
    }
  }
  return count;
}

const n = Number(process.argv[2]);
for (let i = 0; i < 3; i++) {
  const m = (1 << (n - i)) * 10000;
  console.log(`Primes up to ${String(m).padStart(8)} ${String(sieve(m)).padStart(8)}`);
}
