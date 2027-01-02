function fannkuch(n) {
  const perm = [], perm1 = [], count = [];
  let max = 0, sum = 0, r = n, even = true;
  for (let i = 0; i < n; i++) {
    perm.push(0);
    perm1.push(i);
    count.push(0);
  }
  for (;;) {
    while (r !== 1) {
      count[r - 1] = r;
      r--;
    }
    for (let i = 0; i < n; i++) perm[i] = perm1[i];
    let flips = 0;
    let k = perm[0];
    while (k !== 0) {
      let i = 0, j = k;
      while (i < j) {
        const t = perm[i];
        perm[i] = perm[j];
        perm[j] = t;
        i++;
        j--;
      }
      flips++;
      k = perm[0];
    }
    if (flips > max) max = flips;
    sum += even ? flips : -flips;
    for (;;) {
      if (r === n) return [sum, max];
      const first = perm1[0];
      for (let i = 0; i < r; i++) perm1[i] = perm1[i + 1];
      perm1[r] = first;
      count[r]--;
      if (count[r] > 0) break;
      r++;
    }
    even = !even;
  }
}

const n = Number(process.argv[2]);
const [sum, max] = fannkuch(n);
console.log(`${sum}\nPfannkuchen(${n}) = ${max}`);
