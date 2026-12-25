--@ other small=10
-- Keeps a history of an edited configuration file: line diffs between
-- revisions, unified output, patches applied forward and backward.

local REVISIONS = tonumber(arg and arg[1]) or 550

local seed = 65537
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n + 1
end

local function lines(text)
  local out = {}
  for l in (text .. "\n"):gmatch("(.-)\n") do out[#out + 1] = l end
  return out
end

local function startingFile()
  local keys = { "timeout", "retries", "host", "port", "user", "cache_size", "verbose", "path" }
  local out = {}
  for section = 1, 16 do
    out[#out + 1] = "[service" .. section .. "]"
    for k, key in ipairs(keys) do
      if (section + k) % 4 ~= 0 then out[#out + 1] = key .. " = " .. (section * 7 + k * k) end
    end
    out[#out + 1] = ""
  end
  return table.concat(out, "\n")
end

local function edit(text)
  local list = lines(text)
  for _ = 1, 3 + rand(6) do
    local at = rand(#list)
    local what = rand(4)
    if what == 1 then
      table.insert(list, at, "# note " .. rand(1000))
    elseif what == 2 and #list > 40 then
      table.remove(list, at)
    elseif what == 3 then
      list[at] = list[at]:gsub("%d+", function(d) return tostring(tonumber(d) + 1) end)
    else
      table.insert(list, rand(#list), table.remove(list, at))
    end
  end
  return table.concat(list, "\n")
end

-- longest common subsequence after trimming equal ends
local function diff(old, new)
  local a, b = lines(old), lines(new)
  local head = 0
  while head < #a and head < #b and a[head + 1] == b[head + 1] do head = head + 1 end
  local ea, eb = #a, #b
  while ea > head and eb > head and a[ea] == b[eb] do ea, eb = ea - 1, eb - 1 end
  local len = {}
  for i = ea + 1, head + 1, -1 do
    len[i] = {}
    for j = eb + 1, head + 1, -1 do
      if i > ea or j > eb then
        len[i][j] = 0
      elseif a[i] == b[j] then
        len[i][j] = len[i + 1][j + 1] + 1
      else
        len[i][j] = math.max(len[i + 1][j], len[i][j + 1])
      end
    end
  end
  local script = {}
  local function add(op, text) script[#script + 1] = { op = op, text = text } end
  for i = 1, head do add(" ", a[i]) end
  local i, j = head + 1, head + 1
  while i <= ea or j <= eb do
    if i <= ea and j <= eb and a[i] == b[j] then
      add(" ", a[i])
      i, j = i + 1, j + 1
    elseif j > eb or (i <= ea and len[i + 1][j] >= len[i][j + 1]) then
      add("-", a[i])
      i = i + 1
    else
      add("+", b[j])
      j = j + 1
    end
  end
  for k = ea + 1, #a do add(" ", a[k]) end
  return script
end

local function makeHunks(script, context)
  local hunks, current, quiet = {}, nil, 0
  local oldLine, newLine = 1, 1
  for index, s in ipairs(script) do
    if s.op ~= " " then
      if not current then
        local from = math.max(1, index - context)
        current = { old = oldLine - (index - from), new = newLine - (index - from), items = {} }
        for k = from, index - 1 do table.insert(current.items, script[k]) end
        hunks[#hunks + 1] = current
      end
      table.insert(current.items, s)
      quiet = 0
    elseif current then
      quiet = quiet + 1
      table.insert(current.items, s)
      if quiet >= 2 * context then
        for _ = 1, context do table.remove(current.items) end
        current = nil
      end
    end
    if s.op ~= "+" then oldLine = oldLine + 1 end
    if s.op ~= "-" then newLine = newLine + 1 end
  end
  return hunks
end

local function render(hunks)
  local out = {}
  for _, h in ipairs(hunks) do
    out[#out + 1] = string.format("@@ -%d +%d @@", h.old, h.new)
    for _, s in ipairs(h.items) do out[#out + 1] = s.op .. s.text end
  end
  return table.concat(out, "\n")
end

local function patch(text, unified, backward)
  local source, out, at = lines(text), {}, 1
  local gone, come = backward and "+" or "-", backward and "-" or "+"
  for _, l in ipairs(lines(unified)) do
    local old, new = l:match("^@@ %-(%d+) %+(%d+) @@$")
    if old then
      local start = tonumber(backward and new or old)
      while at < start do out[#out + 1] = source[at]; at = at + 1 end
    else
      local op, body = l:sub(1, 1), l:sub(2)
      if op == come then
        out[#out + 1] = body
      else
        if source[at] ~= body then error("patch does not apply at line " .. at, 0) end
        if op ~= gone then out[#out + 1] = body end
        at = at + 1
      end
    end
  end
  for i = at, #source do out[#out + 1] = source[i] end
  return table.concat(out, "\n")
end

local current = startingFile()
local original = current
local history, added, removed, hunkCount, bytes = {}, 0, 0, 0, 0
for r = 1, REVISIONS do
  local changed = edit(current)
  local script = diff(current, changed)
  for _, s in ipairs(script) do
    if s.op == "+" then added = added + 1 elseif s.op == "-" then removed = removed + 1 end
  end
  local hunks = makeHunks(script, 3)
  history[r] = render(hunks)
  hunkCount, bytes = hunkCount + #hunks, bytes + #history[r]
  if patch(current, history[r]) ~= changed then error("forward patch failed") end
  current = changed
end
local final = current
for r = REVISIONS, 1, -1 do current = patch(current, history[r], true) end

local ok, message = pcall(patch, original, history[REVISIONS])
local hash = 0
for i = 1, #final, 3 do hash = (hash * 257 + final:byte(i)) % 1000000007 end
print(string.format("revisions %d hunks %d +%d -%d bytes %d", REVISIONS, hunkCount, added, removed, bytes))
print("restored: " .. tostring(current == original) .. ", stale patch: " .. (ok and "applied" or message))
print(string.format("final lines %d hash %d", #lines(final), hash))
