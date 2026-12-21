-- Web server log analyser: parses lines in the "combined" format, keeps
-- totals per path, client, status and hour, and writes a text report.

local MONTHS = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
                 Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12 }

local PATTERN = '^(%S+) %S+ (%S+) %[(%d+)/(%a+)/(%d+):(%d+):(%d+):(%d+) [^%]]*%] ' ..
                '"(%u+) (%S+) [^"]*" (%d+) (%S+) "([^"]*)" "([^"]*)" (%d+)$'

local function parseLine(line)
  local ip, user, day, month, year, hour, min, sec, method, url, status, size, referer, agent, micros =
    line:match(PATTERN)
  if not ip then return nil end
  local path, query = url:match("^([^?]*)%??(.*)$")
  return {
    ip = ip, user = user ~= "-" and user or nil,
    date = string.format("%s-%02d-%s", year, MONTHS[month], day),
    hour = tonumber(hour), second = hour * 3600 + min * 60 + sec,
    method = method, path = path, query = query,
    status = tonumber(status), size = tonumber(size) or 0,
    referer = referer, agent = agent, micros = tonumber(micros),
  }
end

local function browser(agent)
  if agent:find("bot", 1, true) or agent:find("spider", 1, true) then return "robot" end
  return agent:match("(Firefox)/") or agent:match("(Chrome)/") or agent:match("(Safari)/") or "other"
end

local function bump(counters, key, amount)
  counters[key] = (counters[key] or 0) + (amount or 1)
end

-- Keys of a table of counters, largest count first, ties by name
local function ranking(counters, limit)
  local keys = {}
  for key in pairs(counters) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b)
    if counters[a] ~= counters[b] then return counters[a] > counters[b] end
    return a < b
  end)
  for i = #keys, limit + 1, -1 do keys[i] = nil end
  return keys
end

local function percentile(sorted, p)
  return sorted[math.max(1, math.ceil(#sorted * p / 100))] or 0
end

local function analyse(lines)
  local report = { hits = 0, bad = 0, bytes = 0, paths = {}, clients = {}, statuses = {},
                   browsers = {}, hours = {}, times = {}, traffic = {}, searches = {} }
  for _, line in ipairs(lines) do
    local entry = parseLine(line)
    if not entry then
      report.bad = report.bad + 1
    else
      report.hits = report.hits + 1
      report.bytes = report.bytes + entry.size
      bump(report.paths, entry.path)
      bump(report.traffic, entry.path, entry.size)
      bump(report.clients, entry.ip)
      bump(report.statuses, math.floor(entry.status / 100) .. "xx")
      bump(report.browsers, browser(entry.agent))
      bump(report.hours, entry.hour)
      for name, value in entry.query:gmatch("([^&=]+)=([^&]*)") do
        if name == "q" then bump(report.searches, (value:gsub("+", " "):lower())) end
      end
      local times = report.times[entry.path]
      if not times then
        times = {}
        report.times[entry.path] = times
      end
      times[#times + 1] = entry.micros
    end
  end
  return report
end

local function render(report)
  local out = {}
  local function add(...) out[#out + 1] = string.format(...) end
  add("%d requests, %d unreadable, %.1f KiB", report.hits, report.bad, report.bytes / 1024)
  for _, path in ipairs(ranking(report.paths, 10)) do
    local times = report.times[path]
    table.sort(times)
    add("%-28s %6d %5.1f%% %9d  p50 %7.2f ms  p95 %7.2f ms", path, report.paths[path],
      100 * report.paths[path] / report.hits, report.traffic[path],
      percentile(times, 50) / 1000, percentile(times, 95) / 1000)
  end
  for _, section in ipairs { "clients", "statuses", "browsers", "searches" } do
    add("%s:", section:upper())
    for i, key in ipairs(ranking(report[section], 5)) do add("  %d. %-16s %d", i, key, report[section][key]) end
  end
  for hour = 0, 23 do
    local count = report.hours[hour] or 0
    add("%02d %s", hour, ("#"):rep(math.floor(count * 200 / report.hits)))
  end
  return table.concat(out, "\n")
end

------------------------------------------------------------------ sample data
local seed = 8086
local function random(n)
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end
local function pick(list) return list[random(#list)] end

local PATHS = { "/", "/", "/", "/index.html", "/news", "/search", "/search", "/img/logo.png",
                "/css/site.css", "/js/app.js", "/api/items", "/about", "/feed.xml" }
local WORDS = { "Lua", "Tables", "string+Patterns", "closures", "coroutine", "GC+pause", "metatables" }
local AGENTS = {
  "Mozilla/5.0 (X11; Linux x86_64; rv:120.0) Gecko/20100101 Firefox/120.0",
  "Mozilla/5.0 (Windows NT 10.0; Win64) AppleWebKit/537.36 Chrome/119.0 Safari/537.36",
  "Mozilla/5.0 (Macintosh; Intel Mac OS X) Version/17.0 Safari/605.1.15",
  "examplebot/2.1 (+http://example.org/bot)", "curl/8.4.0",
}

local function makeLine(i, count)
  if random(200) == 1 then return "-- log rotated --" end
  local second = math.floor(i * 86399 / count)
  local path = pick(PATHS)
  if path == "/search" then path = path .. "?q=" .. pick(WORDS) .. "&page=" .. random(3) end
  local status = pick { 200, 200, 200, 200, 304, 404, 500 }
  return string.format('10.0.%d.%d - %s [%02d/Oct/2024:%02d:%02d:%02d +0000] "%s %s HTTP/1.1" %d %s "-" "%s" %d',
    random(4), random(60), random(5) == 1 and "ana" or "-", 7,
    math.floor(second / 3600), math.floor(second / 60) % 60, second % 60,
    random(9) == 1 and "POST" or "GET", path, status,
    status == 304 and "-" or string.format("%d", random(40000)), pick(AGENTS), random(90000) + 300)
end

local N = tonumber(arg and arg[1]) or 56000
local lines = {}
for i = 1, N do lines[i] = makeLine(i, N) end
local report = analyse(lines)
local text = render(report)
local check = 0
for i = 1, #text do check = (check * 31 + text:byte(i)) % 1000003 end
print(string.format("accesslog hits=%d bad=%d bytes=%d report=%d check=%d",
  report.hits, report.bad, report.bytes, #text, check))
