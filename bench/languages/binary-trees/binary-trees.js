class Node {
  constructor(left, right) {
    this.left = left;
    this.right = right;
  }
}

function bottomUp(depth) {
  if (depth > 0) return new Node(bottomUp(depth - 1), bottomUp(depth - 1));
  return new Node(null, null);
}

function check(node) {
  if (node.left === null) return 1;
  return 1 + check(node.left) + check(node.right);
}

const n = Number(process.argv[2]);
const minDepth = 4;
const maxDepth = Math.max(minDepth + 2, n);
console.log(`stretch tree of depth ${maxDepth + 1}\t check: ${check(bottomUp(maxDepth + 1))}`);
const longLived = bottomUp(maxDepth);
for (let depth = minDepth; depth <= maxDepth; depth += 2) {
  const iterations = 1 << (maxDepth - depth + minDepth);
  let sum = 0;
  for (let i = 0; i < iterations; i++) sum += check(bottomUp(depth));
  console.log(`${iterations}\t trees of depth ${depth}\t check: ${sum}`);
}
console.log(`long lived tree of depth ${maxDepth}\t check: ${check(longLived)}`);
