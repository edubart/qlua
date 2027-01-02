local IM, IA, IC = 139968, 3877, 29573
local WIDTH = 60

local write, concat = io.write, table.concat
local seed = 42

local function random(max)
  seed = (seed * IA + IC) % IM
  return max * seed / IM
end

local alu =
  "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG" ..
  "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA" ..
  "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT" ..
  "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA" ..
  "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG" ..
  "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC" ..
  "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"

local iub = {
  { c = "a", p = 0.27 }, { c = "c", p = 0.12 }, { c = "g", p = 0.12 }, { c = "t", p = 0.27 }, { c = "B", p = 0.02 },
  { c = "D", p = 0.02 }, { c = "H", p = 0.02 }, { c = "K", p = 0.02 }, { c = "M", p = 0.02 }, { c = "N", p = 0.02 },
  { c = "R", p = 0.02 }, { c = "S", p = 0.02 }, { c = "V", p = 0.02 }, { c = "W", p = 0.02 }, { c = "Y", p = 0.02 },
}

local homoSapiens = {
  { c = "a", p = 0.3029549426680 }, { c = "c", p = 0.1979883004921 },
  { c = "g", p = 0.1975473066391 }, { c = "t", p = 0.3015094502008 },
}

local function makeCumulative(frequencies)
  local p = 0.0
  for i = 1, #frequencies do
    p = p + frequencies[i].p
    frequencies[i].p = p
  end
end

local function selectRandom(frequencies)
  local r = random(1.0)
  local i = 1
  while r >= frequencies[i].p do i = i + 1 end
  return frequencies[i].c
end

local function repeatFasta(header, s, n)
  write(">", header, "\n")
  local size, at = #s, 1
  while n > 0 do
    local m = math.min(n, WIDTH)
    local line = {}
    for i = 1, m do
      line[i] = s:sub(at, at)
      at = at + 1
      if at > size then at = 1 end
    end
    line[m + 1] = "\n"
    write(concat(line))
    n = n - m
  end
end

local function randomFasta(header, frequencies, n)
  write(">", header, "\n")
  while n > 0 do
    local m = math.min(n, WIDTH)
    local line = {}
    for i = 1, m do line[i] = selectRandom(frequencies) end
    line[m + 1] = "\n"
    write(concat(line))
    n = n - m
  end
end

local n = tonumber(arg[1])
makeCumulative(iub)
makeCumulative(homoSapiens)
repeatFasta("ONE Homo sapiens alu", alu, n * 2)
randomFasta("TWO IUB ambiguity codes", iub, n * 3)
randomFasta("THREE Homo sapiens frequency", homoSapiens, n * 5)
