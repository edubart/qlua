--@ other small=3
-- String-library workload: concatenation, table.concat, string.format,
-- sub/byte/char/find/gsub/rep/upper and a word-frequency count.

local N = tonumber(arg and arg[1]) or 400

local WORDS = {
  "lorem", "ipsum", "dolor", "sit", "amet", "consectetur", "adipiscing",
  "elit", "sed", "do", "eiusmod", "tempor", "incididunt", "ut", "labore",
  "et", "dolore", "magna", "aliqua", "enim", "ad", "minim", "veniam",
  "quis", "nostrud", "exercitation", "ullamco", "laboris", "nisi",
  "aliquip", "ex", "ea", "commodo", "consequat",
}

local seed = 12345
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n + 1
end

-- Build a paragraph of text from random words, using a buffer.
local function make_text(nwords)
  local buf = {}
  for i = 1, nwords do
    local w = WORDS[rand(#WORDS)]
    if i % 11 == 0 then
      w = w .. ","
    elseif i % 17 == 0 then
      w = w .. "."
    end
    buf[#buf + 1] = w
  end
  return table.concat(buf, " ")
end

-- Count word frequencies with a string-keyed hash table.
local function word_freq(text)
  local freq = {}
  for w in string.gmatch(text, "%a+") do
    freq[w] = (freq[w] or 0) + 1
  end
  -- Deterministic summary: walk the known vocabulary in order.
  local sum = 0
  for i = 1, #WORDS do
    local c = freq[WORDS[i]] or 0
    sum = sum + c * i
  end
  return sum
end

-- Capitalize every word, then strip punctuation.
local function transform(text)
  local s = string.gsub(text, "(%a)(%a*)", function(first, rest)
    return string.upper(first) .. rest
  end)
  s = string.gsub(s, "[,.]", "")
  return s
end

-- Byte-level checksum plus a Caesar shift rebuilt with string.char.
local function caesar(text)
  local out = {}
  local sum = 0
  for i = 1, #text do
    local b = string.byte(text, i)
    sum = sum + b
    if b >= 97 and b <= 122 then
      b = (b - 97 + 3) % 26 + 97
    end
    out[i] = string.char(b)
  end
  return table.concat(out), sum
end

-- Find every occurrence of a plain needle.
local function count_find(text, needle)
  local count, pos = 0, 1
  while true do
    local s, e = string.find(text, needle, pos, true)
    if not s then break end
    count = count + 1
    pos = e + 1
  end
  return count
end

-- Build a report line by line with string.format and incremental '..'.
local function report(text)
  local acc = ""
  for i = 1, 40 do
    local piece = string.sub(text, i * 7, i * 7 + 12)
    acc = acc .. string.format("%03d:%-14s|%5.2f;", i, piece, i / 8)
  end
  return #acc + #string.rep("ab", 50, "-")
end

local check = 0
for iter = 1, N do
  local text = make_text(2000)
  check = check + #text
  check = check + word_freq(text)
  local t = transform(text)
  check = check + #t + string.byte(t, 1 + iter % #t)
  local c, bsum = caesar(text)
  check = check + bsum + string.byte(c, #c)
  check = check + count_find(text, "dolor") + count_find(c, "groru")
  check = check + report(text)
  check = check % 1000000007
end

print(string.format("strings %d", check))
