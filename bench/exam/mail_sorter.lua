--@ other small=316
-- Mail box tool: reads messages in mbox form, decodes headers and quoted-printable
-- bodies, files them with user rules, groups them in threads and prints a digest.

local MESSAGES = tonumber(arg and arg[1]) or 15000

local state = 424243
local function rand(n)
  state = (state * 48271) % 2147483647
  return state % n + 1
end

local people = {
  { "Marta Lind", "marta@orchard.example" }, { "Piet de Wit", "piet@boats.example" },
  { "Newsdesk", "news@daily.example" }, { "Joao Alves", "joao@orchard.example" },
  { "Billing", "invoices@power.example" }, { "Aunt Rose", "rose@family.example" },
}
local topics = { "Apple harvest", "Rudder repair", "Your invoice 2023-11", "Birthday on Sunday",
  "Weekly headlines", "Lost umbrella", "Meeting notes" }
local sentences = {
  "Could you have a look at this before Friday?", "The price is =E2=82=AC 25 all together.",
  "I have attached the list, please add what is missing, and tell the others that we start at nine =\nsharp.",
  "Thanks, that works for me.", "From here it is only ten minutes on foot.", "Nothing new on our side.",
}

local function compose(i, sent)
  local who, parent = people[rand(#people)], nil
  local subject = topics[rand(#topics)]
  if i > 3 and rand(10) <= 6 then
    parent = sent[i - rand(math.min(i - 1, 40))]
    subject = "Re: " .. parent.subject:gsub("^Re: ", "")
  end
  local id = string.format("<%06d.%d@mail.example>", i, rand(999))
  local out = {
    "From " .. who[2] .. " Mon Nov 6 2023",
    string.format('From: "%s" <%s>', who[1], who[2]),
    "To: me@home.example,\n\tlist@home.example",
    "Subject: " .. subject,
    "Message-ID: " .. id,
  }
  if parent then out[#out + 1] = "In-Reply-To: " .. parent.id end
  if rand(5) == 1 then out[#out + 1] = "X-Spam-Score: " .. rand(9) end
  out[#out + 1] = "Content-Transfer-Encoding: quoted-printable"
  out[#out + 1] = ""
  if parent then out[#out + 1] = "> " .. sentences[rand(#sentences)]:gsub("=\n", "") end
  for _ = 1, 1 + rand(4) do
    out[#out + 1] = (sentences[rand(#sentences)]:gsub("^From ", ">From "))
  end
  sent[i] = { id = id, subject = subject }
  return table.concat(out, "\n") .. "\n"
end

local mbox = {}
do
  local sent = {}
  for i = 1, MESSAGES do mbox[i] = compose(i, sent) end
end
mbox = table.concat(mbox, "\n")

---- reading

local function lines(text)
  return text:gmatch("([^\n]*)\n")
end

local function messages(text)
  return coroutine.wrap(function()
    local current
    for line in lines(text) do
      if line:sub(1, 5) == "From " then
        if current then coroutine.yield(current) end
        current = {}
      else
        current[#current + 1] = line
      end
    end
    if current then coroutine.yield(current) end
  end)
end

local function decodeQuoted(s)
  s = s:gsub("=\n", "")
  return (s:gsub("=(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local Message = {}
Message.__index = Message

function Message.parse(raw)
  local headers, last, i = {}, nil, 1
  while raw[i] and raw[i] ~= "" do
    local line = raw[i]
    if line:find("^%s") and last then
      headers[last] = headers[last] .. " " .. line:gsub("^%s+", "")
    else
      local name, value = line:match("^([%w%-]+):%s*(.*)$")
      if name then
        last = name:lower()
        headers[last] = value
      end
    end
    i = i + 1
  end
  local body = table.concat(raw, "\n", i + 1)
  if (headers["content-transfer-encoding"] or ""):lower() == "quoted-printable" then body = decodeQuoted(body) end
  local name, address = headers.from:match('^"([^"]*)" <([^>]+)>$')
  return setmetatable({ headers = headers, body = body:gsub("\n>From ", "\nFrom "), name = name, address = address,
    id = headers["message-id"], replies = {} }, Message)
end

function Message:header(name) return self.headers[name:lower()] or "" end
function Message:subject() return (self:header("Subject"):gsub("^[Rr][Ee]:%s*", "")) end
function Message:ownText()
  local keep = {}
  for line in lines(self.body .. "\n") do
    if line:sub(1, 1) ~= ">" then keep[#keep + 1] = line end
  end
  return table.concat(keep, " ")
end

---- filing rules, the first that matches wins

local function from(domain) return function(m) return m.address:sub(-#domain) == domain end end
local function subject(pattern) return function(m) return m:header("Subject"):find(pattern) ~= nil end end
local function any(...)
  local tests = { ... }
  return function(m)
    for _, t in ipairs(tests) do if t(m) then return true end end
    return false
  end
end

local rules = {
  { "junk", function(m) return (tonumber(m:header("X-Spam-Score")) or 0) >= 7 end },
  { "bills", any(from("@power.example"), subject("[Ii]nvoice")) },
  { "news", from("@daily.example") },
  { "family", any(from("@family.example"), subject("Birthday")) },
  { "work", from("@orchard.example") },
  { "inbox", function() return true end },
}

local folders, order, byId = {}, {}, {}
for _, r in ipairs(rules) do folders[r[1]] = {}; order[#order + 1] = r[1] end

local all = {}
for raw in messages(mbox) do
  local m = Message.parse(raw)
  all[#all + 1], byId[m.id] = m, m
  for _, r in ipairs(rules) do
    if r[2](m) then
      table.insert(folders[r[1]], m)
      break
    end
  end
end

local roots = {}
for _, m in ipairs(all) do
  local parent = byId[m:header("In-Reply-To")]
  if parent then table.insert(parent.replies, m) else roots[#roots + 1] = m end
end

local function measure(m)
  local count, depth = 1, 1
  for _, r in ipairs(m.replies) do
    local c, d = measure(r)
    count, depth = count + c, math.max(depth, d + 1)
  end
  return count, depth
end

local sum, longest = 0, { count = 0 }
for i, m in ipairs(roots) do
  local count, depth = measure(m)
  if count > longest.count then longest = { count = count, depth = depth, root = m } end
  sum = (sum * 31 + count * 100 + depth + i) % 1000000007
end
for _, name in ipairs(order) do
  local size, names = 0, {}
  for _, m in ipairs(folders[name]) do
    local text = m:ownText()
    size = size + #text
    names[m.name] = (names[m.name] or 0) + 1
    for w in text:gmatch("%a+") do sum = (sum * 7 + #w + w:byte()) % 1000000007 end
  end
  local list = {}
  for n in pairs(names) do list[#list + 1] = n end
  table.sort(list, function(a, b) return names[a] > names[b] or names[a] == names[b] and a < b end)
  print(string.format("%-7s %5d messages %8d bytes, most from %s", name, #folders[name], size, list[1] or "nobody"))
end
print(string.format("%d threads, longest '%s' with %d messages, %d deep", #roots, longest.root:subject(),
  longest.count, longest.depth))
print(string.format("checksum %d", sum))
