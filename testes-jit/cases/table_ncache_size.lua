-- The size check of the per-site node cache (T_CVALID, ljit_s_table.c;
-- mutant t1.ncache.size).  A site that found its key at node 'i' of a big
-- table must not look at that offset from the node array of a smaller one:
-- behind a one-node array {KEY = j} lie the arrays of other such tables,
-- with the same key and another value.  This works on every string-hash seed:
-- the big table is full, so 'pairs' visits its nodes in order and tells
-- which key is at node i; a one-node table has its key at node 0.  Nodes are
-- 24 bytes in blocks of 32, so every fourth node of the big table is at the
-- distance of another block (also with malloc, which puts the 64-byte Table
-- in between: every 96 bytes).
local N = 64
local big = {}
for i = 1, N do big["k" .. i] = -i end
local keys = {}      -- keys[i]: the key at node i - 1
for k in pairs(big) do keys[#keys + 1] = k end
assert(#keys == N)

local wrong = 0
for i = 4, N - 1, 4 do
  local key = keys[i + 1]
  local get = load("local t = ... return t." .. key)
  local new = load("local v = ... return {" .. key .. " = v}")
  local small = {}
  for j = 1, 300 do small[j] = new(j) end
  for j = 1, 300 do
    if get(big) ~= big[key] then wrong = wrong + 1 end   -- fills the cache
    if get(small[j]) ~= j then wrong = wrong + 1 end
  end
end
print("wrong values", wrong)
