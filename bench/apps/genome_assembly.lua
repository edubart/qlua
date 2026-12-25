--@ other small=250
-- Puts a genome together from short sequencing reads: simulates the reads
-- (both strands, with errors), counts their k-mers, throws away the rare
-- ones, joins the others to contigs where the way is unique and compares the
-- contigs with the genome.
-- Usage: genome_assembly.lua [genome length]

local LENGTH = tonumber(arg and arg[1]) or 24000
local K = 21
local READ = 90
local COVERAGE = 16
local ERROR_RATE = 0.004
local SOLID = 3

local seed = 65537
local function random(n)       -- 1..n
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end

local BASES = { "A", "C", "G", "T" }
local PAIR = { A = "T", C = "G", G = "C", T = "A" }

local function revcomp(s)
  return (s:reverse():gsub(".", PAIR))
end

local function make_genome(length)
  local t = {}
  for i = 1, length do t[i] = BASES[random(4)] end
  local g = table.concat(t)
  -- repeats, one of them on the other strand
  local len = math.floor(length / 40)
  local copy = g:sub(len + 1, 2 * len)
  local mid, far = math.floor(length / 2), math.floor(length * 0.8)
  g = g:sub(1, mid) .. copy .. g:sub(mid + len + 1, far) .. revcomp(copy) .. g:sub(far + len + 1)
  assert(#g == length)
  return g
end

local function sequence_reads(genome)
  local reads, errors = {}, 0
  for i = 1, math.floor(#genome * COVERAGE / READ) do
    local at = random(#genome - READ + 1)
    local read = genome:sub(at, at + READ - 1)
    if random(2) == 1 then read = revcomp(read) end
    for p = 1, READ do
      if random(1000000) <= ERROR_RATE * 1000000 then
        local old = read:sub(p, p)
        local new
        repeat new = BASES[random(4)] until new ~= old
        read = read:sub(1, p - 1) .. new .. read:sub(p + 1)
        errors = errors + 1
      end
    end
    reads[i] = read
  end
  return reads, errors
end

-- A k-mer and its reverse complement are the same molecule: the smaller of
-- the two names stands for both.
local function canonical(kmer)
  local other = revcomp(kmer)
  if other < kmer then return other end
  return kmer
end

local function count_kmers(reads)
  local count, order = {}, {}
  for _, read in ipairs(reads) do
    local back = revcomp(read)
    local n = #read
    for i = 1, n - K + 1 do
      local a = read:sub(i, i + K - 1)
      local b = back:sub(n - i - K + 2, n - i + 1)
      if b < a then a = b end
      local c = count[a]
      if c then
        count[a] = c + 1
      else
        count[a] = 1
        order[#order + 1] = a
      end
    end
  end
  return count, order
end

local function histogram(count)
  local h = {}
  for _, c in pairs(count) do h[c] = (h[c] or 0) + 1 end
  return h
end

local function next_kmers(count, kmer)
  local stem, found, last = kmer:sub(2), 0, nil
  for _, base in ipairs(BASES) do
    local s = stem .. base
    if (count[canonical(s)] or 0) >= SOLID then found, last = found + 1, s end
  end
  return found, last
end

-- Follows the only way to the right from kmer; returns the bases it adds.
local function extend(count, used, kmer)
  local added = {}
  while true do
    local n, following = next_kmers(count, kmer)
    if n ~= 1 then break end
    local name = canonical(following)
    if used[name] then break end
    -- going back from there must lead here and nowhere else
    if next_kmers(count, revcomp(following)) ~= 1 then break end
    used[name] = true
    added[#added + 1] = following:sub(-1)
    kmer = following
  end
  return table.concat(added)
end

local function assemble(count, order)
  local used, contigs = {}, {}
  for _, kmer in ipairs(order) do
    if count[kmer] >= SOLID and not used[kmer] then
      used[kmer] = true
      local right = extend(count, used, kmer)
      local left = extend(count, used, revcomp(kmer))
      contigs[#contigs + 1] = revcomp(left) .. kmer .. right
    end
  end
  table.sort(contigs, function(a, b)
    if #a ~= #b then return #a > #b end
    return a < b
  end)
  return contigs
end

local function n50(contigs, total)
  local sum = 0
  for _, c in ipairs(contigs) do
    sum = sum + #c
    if 2 * sum >= total then return #c end
  end
  return 0
end

local function compare(genome, contigs)
  local other = revcomp(genome)
  local covered, exact, right_bases, total = {}, 0, 0, 0
  for _, c in ipairs(contigs) do
    total = total + #c
    local hit = false
    for strand, g in ipairs { genome, other } do
      local from, to = g:find(c, 1, true)
      while from do
        hit = true
        for i = from, to do covered[strand == 1 and i or #g + 1 - i] = true end
        from, to = g:find(c, from + 1, true)
      end
    end
    if hit then exact, right_bases = exact + 1, right_bases + #c end
  end
  local n = 0
  for i = 1, #genome do if covered[i] then n = n + 1 end end
  return exact, right_bases, total, n
end

local function checksum(s)
  local h = 7
  for c in s:gmatch(".") do h = (h * 131 + c:byte()) % 2147483647 end
  return h
end

local genome = make_genome(LENGTH)
if revcomp(revcomp(genome)) ~= genome then error("revcomp is wrong") end
local reads, errors = sequence_reads(genome)
local count, order = count_kmers(reads)
local h = histogram(count)
local all = 0
for times, kinds in pairs(h) do all = all + times * kinds end
if all ~= #reads * (READ - K + 1) then error("k-mers are lost") end

local contigs = assemble(count, order)
local exact, right_bases, total, covered = compare(genome, contigs)
if right_bases < 0.9 * total then error("the contigs are not from this genome") end

local gc = select(2, genome:gsub("[GC]", ""))
print(string.format("genome %d bases, %.2f%% GC, checksum %d", #genome, 100 * gc / #genome, checksum(genome)))
print(string.format("%d reads with %d errors, %d different k-mers, %d once, %d twice", #reads, errors,
  #order, h[1] or 0, h[2] or 0))
print(string.format("%d contigs (%d exact), %d bases, longest %d, N50 %d", #contigs, exact, total,
  #contigs[1], n50(contigs, total)))
print(string.format("%.2f%% of the genome covered, checksum %d", 100 * covered / #genome,
  checksum(table.concat(contigs, "N"))))
