--@ other small=2000
-- k-nucleotide, after the task of the Computer Language Benchmarks Game: counts
-- all substrings of 1 to 18 letters of a generated DNA sequence in tables keyed by
-- the substring, and sorts the short ones by frequency.

local sub, format = string.sub, string.format

-- the generator and the letter frequencies of the Benchmarks Game's 'fasta'
local seed = 42
local function random()
  seed = (seed * 3877 + 29573) % 139968
  return seed / 139968
end

local function sequence(n)
  local letters = { "A", "C", "G", "T" }
  local upto = { 0.3029549426680, 0.5009432431601, 0.6984905497992, 1 }
  local out = {}
  for i = 1, n do
    local r, k = random(), 1
    while r >= upto[k] do k = k + 1 end
    out[i] = letters[k]
  end
  return table.concat(out)
end

local function count(seq, k)
  local freq = {}
  for i = 1, #seq - k + 1 do
    local s = sub(seq, i, i + k - 1)
    freq[s] = (freq[s] or 0) + 1
  end
  return freq
end

local function report(seq, k)
  local freq, keys, out = count(seq, k), {}, {}
  for s in pairs(freq) do keys[#keys + 1] = s end
  table.sort(keys, function(a, b)
    if freq[a] ~= freq[b] then return freq[a] > freq[b] end
    return a < b
  end)
  for i, s in ipairs(keys) do
    out[i] = format("%s %.3f", s, freq[s] * 100 / (#seq - k + 1))
  end
  return table.concat(out, " ", 1, 2)
end

local N = tonumber(arg and arg[1]) or 1300000
local seq = sequence(N)
local out = { report(seq, 1), report(seq, 2), report(seq, 6) }
for _, s in ipairs { "GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT" } do
  out[#out + 1] = format("%d", count(seq, #s)[s] or 0)
end
print("knucleotide " .. table.concat(out, " "))
