--@ other small=2004
-- Generates web server log lines, parses them back with patterns and prints a
-- short traffic report: busiest pages, status codes, visitors, slow requests.

local LINES = tonumber(arg and arg[1]) or 90000

local seed = 4711
local function rand(n)
  seed = (seed * 48271) % 2147483647
  return seed % n + 1
end

local pages = {
  "/", "/index.html", "/products", "/products/view", "/cart", "/checkout",
  "/img/logo.png", "/css/site.css", "/js/app.js", "/blog", "/blog/2021/hello-world",
  "/admin/login", "/api/v1/items", "/api/v1/users", "/favicon.ico",
}
local agents = {
  "Mozilla/5.0 (X11; Linux x86_64) Firefox/115.0",
  "Mozilla/5.0 (Windows NT 10.0) Chrome/120.0",
  "curl/8.1.2",
  "Googlebot/2.1 (+http://www.google.com/bot.html)",
}
local codes = { 200, 200, 200, 200, 200, 304, 301, 404, 500 }
local months = { "Jan", "Feb", "Mar" }

local function fakeLine(i)
  local minute = math.floor(i / 40)
  local path = pages[math.min(rand(#pages), rand(#pages))]
  if rand(4) == 1 then path = path .. "?id=" .. rand(500) .. "&ref=mail%20list" end
  if rand(300) == 1 then return "-- log rotated --" end
  return string.format('10.%d.%d.%d - - [%02d/%s/2024:%02d:%02d:%02d +0000] "%s %s HTTP/1.1" %d %d "%s" %d',
    rand(3), rand(4), rand(60), math.floor(minute / 1440) % 28 + 1, months[rand(3)],
    math.floor(minute / 60) % 24, minute % 60, rand(60) - 1,
    rand(8) == 1 and "POST" or "GET", path, codes[rand(#codes)], rand(40000), agents[rand(#agents)],
    rand(900) + (rand(50) == 1 and 2000 or 0))
end

local linePattern = '^(%S+) %S+ %S+ %[([^%]]+)%] "(%u+) (%S+) [^"]*" (%d+) (%d+) "([^"]*)" (%d+)$'

local function urldecode(s)
  s = s:gsub("+", " ")
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local function parseQuery(url)
  local path, query = url:match("^([^?]*)%??(.*)$")
  local params = {}
  for k, v in query:gmatch("([^&=]+)=([^&=]*)") do params[urldecode(k)] = urldecode(v) end
  return path, params
end

local function parseLine(line)
  local ip, stamp, method, url, status, bytes, agent, ms = line:match(linePattern)
  if not ip then return nil, "malformed" end
  local path, params = parseQuery(url)
  return {
    ip = ip, hour = tonumber(stamp:match("^[^:]+:(%d%d)")), method = method, path = path,
    params = params, status = tonumber(status), bytes = tonumber(bytes), agent = agent, ms = tonumber(ms),
  }
end

local Counter = {}
Counter.__index = Counter
function Counter.new() return setmetatable({ counts = {}, distinct = 0 }, Counter) end
function Counter:add(key, n)
  local old = self.counts[key]
  if not old then
    self.distinct = self.distinct + 1
    old = 0
  end
  self.counts[key] = old + (n or 1)
end
function Counter:top(limit)
  local list = {}
  for k, v in pairs(self.counts) do list[#list + 1] = { key = k, count = v } end
  table.sort(list, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.key < b.key
  end)
  while #list > limit do table.remove(list) end
  return list
end

local byPath, byStatus, byIp, byFamily, byHour = Counter.new(), Counter.new(), Counter.new(), Counter.new(), Counter.new()
local bad, bytes, slow, mail, bots = 0, 0, 0, 0, 0

for i = 1, LINES do
  local entry = parseLine(fakeLine(i))
  if not entry then
    bad = bad + 1
  else
    byPath:add(entry.path, entry.bytes)
    byStatus:add(entry.status)
    byIp:add(entry.ip)
    byHour:add(entry.hour)
    byFamily:add(entry.agent:match("^(%a+)"):lower())
    bytes = bytes + entry.bytes
    if entry.ms > 2000 then slow = slow + 1 end
    if entry.params.ref == "mail list" then mail = mail + tonumber(entry.params.id) end
    if entry.agent:find("bot", 1, true) then bots = bots + 1 end
  end
end

local function render(counter, limit)
  local parts = {}
  for _, e in ipairs(counter:top(limit)) do parts[#parts + 1] = e.key .. "=" .. e.count end
  return table.concat(parts, " ")
end

print("by bytes: " .. render(byPath, 3))
print("statuses: " .. render(byStatus, 5))
print("clients:  " .. render(byFamily, 4))
print(string.format("visitors %d hours %d slow %d bots %d mail %d bad %d bytes %d", byIp.distinct, byHour.distinct, slow, bots, mail, bad, bytes))
