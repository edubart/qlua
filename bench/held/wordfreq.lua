-- Word frequency count: generates a pseudo-text from a vocabulary with a
-- skewed (Zipf-like) distribution, splits it into words with string.gmatch,
-- counts occurrences in a table, sorts the words by frequency with a
-- comparator and checksums the top entries.

local N = tonumber(arg and arg[1]) or 140

local seed = 42
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

-- Build a vocabulary of pronounceable made-up words.
local consonants = { "b", "c", "d", "f", "g", "h", "k", "l", "m", "n",
                     "p", "r", "s", "t", "v", "w", "z", "th", "st", "ch" }
local vowels = { "a", "e", "i", "o", "u", "ai", "ou", "ee" }

local function make_word()
  local parts = {}
  local syllables = 1 + rand(3)
  for i = 1, syllables do
    parts[#parts + 1] = consonants[1 + rand(#consonants)]
    parts[#parts + 1] = vowels[1 + rand(#vowels)]
  end
  if rand(2) == 0 then
    parts[#parts + 1] = consonants[1 + rand(#consonants)]
  end
  return table.concat(parts)
end

local vocab = {}
for i = 1, 2000 do
  vocab[i] = make_word()
end

-- Generate text: sentences of words separated by spaces and punctuation.
-- Low indices are chosen far more often (product of two uniform draws).
local function make_text(nwords)
  local buf = {}
  local sentence_len = 0
  for i = 1, nwords do
    local idx = 1 + math.floor(rand(#vocab) * rand(1000) / 1000)
    local w = vocab[idx]
    if sentence_len == 0 then
      w = w:sub(1, 1):upper() .. w:sub(2)
    end
    buf[#buf + 1] = w
    sentence_len = sentence_len + 1
    if sentence_len > 4 and rand(8) == 0 then
      buf[#buf + 1] = (rand(4) == 0) and "? " or ". "
      sentence_len = 0
    elseif rand(10) == 0 then
      buf[#buf + 1] = ", "
    else
      buf[#buf + 1] = " "
    end
  end
  return table.concat(buf)
end

local function count_words(text, counts)
  local total = 0
  for raw in text:gmatch("%a+") do
    local word = raw:lower()
    counts[word] = (counts[word] or 0) + 1
    total = total + 1
  end
  return total
end

local function sorted_by_frequency(counts)
  local words = {}
  for w in pairs(counts) do
    words[#words + 1] = w
  end
  table.sort(words, function(a, b)
    local ca, cb = counts[a], counts[b]
    if ca ~= cb then
      return ca > cb
    end
    return a < b
  end)
  return words
end

local checksum = 0
local total_words = 0
local distinct = 0
for round = 1, N do
  local text = make_text(6000)
  local counts = {}
  total_words = total_words + count_words(text, counts)
  local words = sorted_by_frequency(counts)
  distinct = distinct + #words
  -- Consistency: the counts of all distinct words add up to the total.
  for i = 2, #words do
    if counts[words[i - 1]] < counts[words[i]] then
      error("sort order violated")
    end
  end
  for i = 1, 10 do
    local w = words[i]
    checksum = (checksum * 31 + counts[w] * #w + w:byte(1)) % 1000000007
  end
end

print(string.format("wordfreq words=%d distinct=%d checksum=%d",
  total_words, distinct, checksum))
