-- Text formatting: word-wrap and fully justify generated paragraphs at
-- several widths (splitting, measuring, padding with string.rep, joining
-- with table.concat), then compare two versions of the formatted text with
-- a line diff based on the longest common subsequence.

local N = tonumber(arg and arg[1]) or 14  -- number of documents

local format, concat, rep = string.format, table.concat, string.rep
local floor = math.floor

local seed = 1234567
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local vocabulary = {}
do
  local syll = { "ka", "lo", "mi", "ne", "ru", "sta", "tor", "vi", "pre", "on",
                 "da", "ex", "qua", "lis", "ber", "an", "ti", "ul", "go", "fe" }
  for i = 1, 300 do
    local w = {}
    for j = 1, 1 + rand(4) do w[j] = syll[rand(#syll) + 1] end
    vocabulary[i] = concat(w)
  end
end

local function gen_paragraph(nwords)
  local words = {}
  local capital = true
  for i = 1, nwords do
    local w = vocabulary[rand(#vocabulary) + 1]
    if capital then w = w:sub(1, 1):upper() .. w:sub(2); capital = false end
    local r = rand(20)
    if r == 0 then w = w .. "."; capital = true
    elseif r == 1 then w = w .. ","
    elseif r == 2 then w = "(" .. w .. ")" end
    words[i] = w
  end
  return concat(words, " ") .. "."
end

---------------------------------------------------------------- wrapping

local function split_words(text)
  local words = {}
  for w in text:gmatch("%S+") do words[#words + 1] = w end
  return words
end

-- greedy wrap; returns a list of lines, each a list of words
local function wrap(words, width)
  local lines, line, len = {}, {}, 0
  for _, w in ipairs(words) do
    local wl = #w
    if len > 0 and len + 1 + wl > width then
      lines[#lines + 1] = line
      line, len = {}, 0
    end
    if len > 0 then len = len + 1 end
    line[#line + 1] = w
    len = len + wl
  end
  if #line > 0 then lines[#lines + 1] = line end
  return lines
end

-- distribute extra spaces between words, leftmost gaps get more
local function justify_line(words, width)
  if #words == 1 then return words[1] end
  local total = 0
  for _, w in ipairs(words) do total = total + #w end
  local gaps = #words - 1
  local spaces = width - total
  local base = floor(spaces / gaps)
  local extra = spaces - base * gaps
  local parts = {}
  for i = 1, #words do
    parts[#parts + 1] = words[i]
    if i <= gaps then
      parts[#parts + 1] = rep(" ", base + ((i <= extra) and 1 or 0))
    end
  end
  return concat(parts)
end

local function format_paragraph(text, width, mode)
  local lines = wrap(split_words(text), width)
  local out = {}
  for i, l in ipairs(lines) do
    local s
    if mode == "justify" and i < #lines then
      s = justify_line(l, width)
    else
      s = concat(l, " ")
      if mode == "right" then
        s = rep(" ", width - #s) .. s
      elseif mode == "center" then
        local pad = width - #s
        s = rep(" ", floor(pad / 2)) .. s
      end
    end
    out[#out + 1] = s
  end
  return out
end

---------------------------------------------------------------- diff

-- LCS table over two arrays of lines; returns edit script counts
local function diff(a, b)
  local n, m = #a, #b
  -- dp[i][j] = LCS length of a[i..n], b[j..m]
  local dp = {}
  for i = n + 1, 1, -1 do
    local row = {}
    dp[i] = row
    local below = dp[i + 1]
    for j = m + 1, 1, -1 do
      if i > n or j > m then
        row[j] = 0
      elseif a[i] == b[j] then
        row[j] = below[j + 1] + 1
      else
        local x, y = below[j], row[j + 1]
        row[j] = x > y and x or y
      end
    end
  end
  local ops = {}
  local i, j = 1, 1
  local same, added, removed = 0, 0, 0
  while i <= n or j <= m do
    if i <= n and j <= m and a[i] == b[j] then
      same = same + 1
      ops[#ops + 1] = "  " .. a[i]
      i, j = i + 1, j + 1
    elseif j <= m and (i > n or dp[i][j + 1] >= dp[i + 1][j]) then
      added = added + 1
      ops[#ops + 1] = "+ " .. b[j]
      j = j + 1
    else
      removed = removed + 1
      ops[#ops + 1] = "- " .. a[i]
      i = i + 1
    end
  end
  assert(same == dp[1][1], "diff walk disagrees with LCS length")
  return ops, same, added, removed
end

-- edit a document: replace, insert and delete some words
local function edit(paragraphs)
  local out = {}
  for p = 1, #paragraphs do
    local words = split_words(paragraphs[p])
    if rand(3) == 0 then
      for _ = 1, 1 + rand(3) do
        local k = rand(#words) + 1
        local r = rand(3)
        if r == 0 then
          words[k] = vocabulary[rand(#vocabulary) + 1]
        elseif r == 1 then
          table.insert(words, k, vocabulary[rand(#vocabulary) + 1])
        elseif #words > 1 then
          table.remove(words, k)
        end
      end
    end
    out[p] = concat(words, " ")
  end
  return out
end

---------------------------------------------------------------- main

-- known answers
do
  local l = format_paragraph("aaa bb c dddd ee", 10, "justify")
  assert(l[1] == "aaa  bb  c" and l[2] == "dddd ee", "justify self-test")
  local ops, same, added, removed = diff({ "a", "b", "c", "d" }, { "a", "c", "x", "d" })
  assert(same == 3 and added == 1 and removed == 1, "diff self-test")
end

local modes = { "left", "justify", "right", "center" }
local total_lines, total_chars, total_same, total_added, total_removed = 0, 0, 0, 0, 0
local checksum = 0
for doc = 1, N do
  local paragraphs = {}
  for p = 1, 30 do paragraphs[p] = gen_paragraph(40 + rand(120)) end
  local edited = edit(paragraphs)
  for _, width in ipairs({ 40, 60, 72 }) do
    local mode = modes[(doc + width) % #modes + 1]
    local before, after = {}, {}
    for p = 1, #paragraphs do
      local la = format_paragraph(paragraphs[p], width, mode)
      local lb = format_paragraph(edited[p], width, mode)
      for i, s in ipairs(la) do
        assert(#s <= width, "line too long")
        if mode == "right" or (mode == "justify" and i < #la and s:find(" ")) then
          assert(#s == width, "line does not fill the width")
        end
        before[#before + 1] = s
      end
      before[#before + 1] = ""
      for _, s in ipairs(lb) do after[#after + 1] = s end
      after[#after + 1] = ""
    end
    local text = concat(before, "\n")
    total_chars = total_chars + #text
    total_lines = total_lines + #before
    local ops, same, added, removed = diff(before, after)
    total_same = total_same + same
    total_added = total_added + added
    total_removed = total_removed + removed
    local patch = concat(ops, "\n")
    for i = 1, #patch, 11 do
      checksum = (checksum * 31 + patch:byte(i)) % 1000000007
    end
  end
end

print(format("textwrap docs=%d lines=%d chars=%d same=%d added=%d removed=%d checksum=%d",
  N, total_lines, total_chars, total_same, total_added, total_removed, checksum))
