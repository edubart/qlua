--@ other small=1777
-- Makes up a web server log, then parses it line by line and writes the kind of
-- report a site owner reads: top pages, visitors, errors, sessions and search words.

local LINES = tonumber(arg and arg[1]) or 95000

local seed = 1234567
local function random(n)
  seed = (seed * 16807) % 2147483647
  return seed % n + 1
end
local function pick(t) return t[random(#t)] end

local paths = { "/", "/index.html", "/shop/list", "/shop/item", "/about", "/blog/2019/tea", "/blog/2020/kettles",
  "/img/logo.png", "/css/site.css", "/search", "/contact", "/old/page.htm", "/admin/login" }
local agents = {
  "Mozilla/5.0 (Windows NT 10.0; Win64) Firefox/118.0", "Mozilla/5.0 (Macintosh) Safari/605.1",
  "Mozilla/5.0 (X11; Linux) Chrome/117.0", "GreenBot/2.1 (+http://bot.example/)", "curl/7.88",
}
local words = { "green", "tea", "pot", "kettle", "black", "gift", "cup", "filter", "travel" }

local function makeLine(clock)
  local path = pick(paths)
  local status = 200
  if path == "/old/page.htm" then status = 404 end
  if path == "/admin/login" then status = random(3) == 1 and 200 or 403 end
  if random(200) == 1 then status = 500 end
  if path == "/search" then
    path = path .. "?q=" .. pick(words) .. "+" .. pick(words) .. "&lang=en"
  elseif path == "/shop/item" then
    path = path .. "?id=" .. random(40)
  end
  return string.format('10.%d.%d.%d - - [%02d/Oct/2023:%02d:%02d:%02d +0000] "%s %s HTTP/1.1" %d %d "-" "%s"',
    random(2), random(6), random(20), math.floor(clock / 86400) + 1, math.floor(clock / 3600) % 24,
    math.floor(clock / 60) % 60, clock % 60, random(12) == 1 and "POST" or "GET", path, status,
    status == 200 and random(40000) or 0, pick(agents))
end

local log = {}
do
  local clock = 0
  for i = 1, LINES do
    clock = clock + random(7) - 1
    log[i] = makeLine(clock)
    if random(500) == 1 then log[i] = log[i]:sub(1, random(60)) end -- a damaged line
  end
end

--------------------------------------------------------------------

local pattern = '^(%S+) %S+ %S+ %[(%d+)/(%a+)/(%d+):(%d+):(%d+):(%d+) [^%]]+%] "(%u+) (%S+) [^"]*" (%d+) (%d+) "([^"]*)" "([^"]*)"$'

local function parse(line)
  local ip, day, _, _, h, m, s, method, url, status, size, _, agent = line:match(pattern)
  if not ip then return nil, "cannot parse" end
  local path, query = url:match("^([^?]*)%??(.*)$")
  return {
    ip = ip, time = ((day - 1) * 24 + h) * 3600 + m * 60 + s, hour = tonumber(h),
    method = method, path = path, query = query, status = tonumber(status),
    size = tonumber(size), agent = agent,
  }
end

local function urldecode(s)
  s = s:gsub("+", " ")
  s = s:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
  return s
end

local function parseQuery(q)
  local t = {}
  for k, v in q:gmatch("([^&=]+)=([^&]*)") do t[urldecode(k)] = urldecode(v) end
  return t
end

local function browser(agent)
  if agent:lower():find("bot", 1, true) then return "robot" end
  for _, name in ipairs { "Firefox", "Chrome", "Safari" } do
    if agent:find(name, 1, true) then return name end
  end
  return "other"
end

local Counter = {}
Counter.__index = Counter
function Counter.new() return setmetatable({ n = {}, total = 0 }, Counter) end
function Counter:add(key, by)
  by = by or 1
  self.n[key] = (self.n[key] or 0) + by
  self.total = self.total + by
end
function Counter:top(limit)
  local list = {}
  for k, v in pairs(self.n) do list[#list + 1] = { key = k, count = v } end
  table.sort(list, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.key < b.key
  end)
  while limit and #list > limit do list[#list] = nil end
  return list
end
function Counter:line(limit)
  local out = {}
  for _, e in ipairs(self:top(limit)) do out[#out + 1] = string.format("%s=%d", e.key, e.count) end
  return table.concat(out, " ")
end

local pages, visitors, statuses = Counter.new(), Counter.new(), Counter.new()
local traffic, browsers, searches = Counter.new(), Counter.new(), Counter.new()
local hours = Counter.new()
local lastSeen, sessions, bad, longest = {}, 0, 0, 0
local current = {}

for number, line in ipairs(log) do
  local r, err = parse(line)
  if not r then
    bad = bad + 1
  else
    pages:add(r.path)
    visitors:add(r.ip)
    statuses:add(r.status .. "")
    browsers:add(browser(r.agent))
    hours:add(string.format("%02dh", r.hour))
    traffic:add(r.path:match("^/[^/]*"), r.size)
    if r.path == "/search" then
      for word in (parseQuery(r.query).q or ""):gmatch("%a+") do searches:add(word) end
    end
    local seen = lastSeen[r.ip]
    if not seen or r.time - seen > 1800 then
      sessions = sessions + 1
      current[r.ip] = 0
    end
    current[r.ip] = current[r.ip] + 1
    longest = math.max(longest, current[r.ip])
    lastSeen[r.ip] = r.time
  end
end

local report = {
  "pages:    " .. pages:line(4), "visitors: " .. visitors:line(4), "status:   " .. statuses:line(),
  "browsers: " .. browsers:line(), "searches: " .. searches:line(4), "bytes:    " .. traffic:line(4),
  "hours:    " .. hours:line(5),
  string.format("%d lines, %d damaged, %d sessions, longest %d", #log, bad, sessions, longest),
}
print(table.concat(report, "\n"))
local sum = 0
for i, line in ipairs(report) do
  for c in line:gmatch(".") do sum = (sum * 31 + c:byte() + i) % 1000003 end
end
print(string.format("checksum %d", sum))
