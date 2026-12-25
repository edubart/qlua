--@ other small=3
-- Analysis of a network capture: builds the capture of many HTTP connections
-- (IPv4 and TCP headers with checksums, packets lost, doubled, damaged and
-- out of order), then decodes the bytes, checks them, puts the streams
-- together, reads the HTTP messages and prints who moved how much.
-- Usage: packet_capture.lua [connections]

local connections = tonumber(arg and arg[1]) or 900

local byte, char, sub, format = string.byte, string.char, string.sub, string.format
local floor = math.floor

local rand
do
  local x = 987654321
  function rand(lo, hi)
    x = x * 48271 % 2147483647
    return lo + x % (hi - lo + 1)
  end
end

-- bytes ---------------------------------------------------------------

local function be16(v) return char(floor(v / 256), v % 256) end
local function be32(v) return be16(floor(v / 65536)) .. be16(v % 65536) end

local function get16(s, i)
  local a, b = byte(s, i, i + 1)
  return a * 256 + b
end

local function get32(s, i)
  local a, b, c, d = byte(s, i, i + 3)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

-- the internet checksum: ones' complement of the ones' complement sum
local function checksum(s)
  local sum = 0
  if #s % 2 == 1 then s = s .. "\0" end
  for i = 1, #s, 2 do
    local a, b = byte(s, i, i + 1)
    sum = sum + a * 256 + b
  end
  while sum > 65535 do sum = sum % 65536 + floor(sum / 65536) end
  return 65535 - sum
end

local function dotted(s) return format("%d.%d.%d.%d", byte(s, 1, 4)) end

-- making the capture --------------------------------------------------

local FIN, SYN, PSH, ACK = 1, 2, 8, 16
local MSS = 536
local ident = 0

local function tcp_packet(src, dst, sport, dport, seq, ack, flags, payload)
  local head = be16(sport) .. be16(dport) .. be32(seq) .. be32(ack) .. char(80, flags) .. be16(65000)
  local pseudo = src .. dst .. char(0, 6) .. be16(20 + #payload)
  local sum = checksum(pseudo .. head .. "\0\0\0\0" .. payload)
  local tcp = head .. be16(sum) .. "\0\0" .. payload
  ident = (ident + 1) % 65536
  local ip = char(69, 0) .. be16(20 + #tcp) .. be16(ident) .. "\64\0" .. char(64, 6)
  sum = checksum(ip .. "\0\0" .. src .. dst)
  return ip .. be16(sum) .. src .. dst .. tcp
end

local hosts = { "www.example.org", "img.example.org", "api.example.com", "static.example.net", "news.example.com" }
local words = { "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa" }

local function make_body(length)
  local t, n = {}, 0
  while n < length do
    local w = words[rand(1, #words)]
    t[#t + 1] = w
    n = n + #w + 1
  end
  return sub(table.concat(t, " "), 1, length)
end

local function send(packets, stream, src, dst, sport, dport, seq, ack)
  for at = 1, #stream, MSS do
    local p = tcp_packet(src, dst, sport, dport, seq + at - 1, ack, PSH + ACK, sub(stream, at, at + MSS - 1))
    local luck = rand(1, 100)
    if luck <= 3 then                  -- damaged, then sent again
      local k = rand(41, #p)
      packets[#packets + 1] = sub(p, 1, k - 1) .. char((byte(p, k) + rand(1, 200)) % 256) .. sub(p, k + 1)
    elseif luck <= 7 then              -- doubled
      packets[#packets + 1] = p
    end
    packets[#packets + 1] = p
    if luck > 90 and #packets > 3 then -- overtakes the one before
      local n = #packets
      packets[n], packets[n - 1] = packets[n - 1], packets[n]
    end
  end
  return seq + #stream
end

local function make_connection(truth)
  local client = char(10, 0, rand(0, 3), rand(1, 40))
  local h = rand(1, #hosts)
  local server, port = char(192, 0, 2, h), rand(20000, 60000)
  local cseq, sseq = rand(1, 2 ^ 30), rand(1, 2 ^ 30)
  local packets = {
    tcp_packet(client, server, port, 80, cseq, 0, SYN, ""),
    tcp_packet(server, client, 80, port, sseq, cseq + 1, SYN + ACK, ""),
  }
  cseq, sseq = cseq + 1, sseq + 1
  for i = 1, rand(1, 4) do
    local path = "/" .. words[rand(1, #words)] .. "/" .. words[rand(1, #words)] .. rand(1, 30)
    local request = "GET " .. path .. " HTTP/1.1\r\nHost: " .. hosts[h] .. "\r\nUser-Agent: demo/1." .. rand(0, 9)
      .. "\r\nAccept: */*\r\n\r\n"
    cseq = send(packets, request, client, server, port, 80, cseq, sseq)
    local missing = rand(1, 12) == 1
    local body = missing and "not found" or make_body(rand(100, 4000))
    local response = (missing and "HTTP/1.1 404 Not Found" or "HTTP/1.1 200 OK") ..
      "\r\nContent-Type: text/plain\r\nContent-Length: " .. #body .. "\r\n\r\n" .. body
    sseq = send(packets, response, server, client, 80, port, sseq, cseq)
    truth.requests = truth.requests + 1
    truth.bytes = truth.bytes + #body
    truth.sum = (truth.sum + checksum(body)) % 1000003
  end
  packets[#packets + 1] = tcp_packet(client, server, port, 80, cseq, sseq, FIN + ACK, "")
  packets[#packets + 1] = tcp_packet(server, client, 80, port, sseq, cseq + 1, FIN + ACK, "")
  return packets
end

-- Several connections are open at a time; each record: time, length, data.
local function make_capture(count, truth)
  local open, records, started, clock = {}, {}, 0, 0
  while started < count or #open > 0 do
    while #open < 12 and started < count do
      open[#open + 1] = { packets = make_connection(truth), at = 1 }
      started = started + 1
    end
    local which = rand(1, #open)
    local c = open[which]
    local p = c.packets[c.at]
    clock = clock + rand(20, 900)
    records[#records + 1] = be32(clock) .. be16(#p) .. p
    c.at = c.at + 1
    if c.at > #c.packets then table.remove(open, which) end
  end
  return table.concat(records)
end

-- reading the capture -------------------------------------------------

local function decode(capture, on_packet)
  local at, bad, good = 1, 0, 0
  while at <= #capture do
    local time, length = get32(capture, at), get16(capture, at + 4)
    local p = sub(capture, at + 6, at + 5 + length)
    at = at + 6 + length
    local ihl = byte(p, 1) % 16 * 4
    local total = get16(p, 3)
    local segment = sub(p, ihl + 1, total)
    local pseudo = sub(p, 13, 20) .. "\0" .. sub(p, 10, 10) .. be16(#segment)
    if checksum(sub(p, 1, ihl)) ~= 0 or checksum(pseudo .. segment) ~= 0 then
      bad = bad + 1
    else
      good = good + 1
      local offset = floor(byte(segment, 13) / 16) * 4
      on_packet {
        time = time, src = dotted(sub(p, 13, 16)), dst = dotted(sub(p, 17, 20)),
        sport = get16(segment, 1), dport = get16(segment, 3), seq = get32(segment, 5),
        flags = byte(segment, 14), data = sub(segment, offset + 1),
      }
    end
  end
  return good, bad
end

local flows, flow_list = {}, {}

local function collect(p)
  local key = p.src .. ":" .. p.sport .. ">" .. p.dst .. ":" .. p.dport
  local f = flows[key]
  local syn = floor(p.flags / SYN) % 2 == 1
  if syn then
    f = { key = key, src = p.src, dst = p.dst, sport = p.sport, dport = p.dport, first = p.time,
          expect = p.seq + 1, waiting = {}, parts = {}, repeated = 0, early = 0 }
    -- a port can be used again later: the new flow takes the name
    flows[key] = f
    flow_list[#flow_list + 1] = f
    return
  end
  if not f then error("no connection for " .. key) end
  f.last = p.time
  if p.data == "" then return end
  if p.seq < f.expect then
    f.repeated = f.repeated + 1
  elseif p.seq > f.expect then
    f.early = f.early + 1
    f.waiting[p.seq] = p.data
  else
    local data = p.data
    while data do
      f.parts[#f.parts + 1] = data
      f.waiting[f.expect] = nil
      f.expect = f.expect + #data
      data = f.waiting[f.expect]
    end
  end
end

local function http_messages(stream, handle)
  local at = 1
  while at <= #stream do
    local stop, body = stream:find("\r\n\r\n", at, true)
    if not stop then error("broken HTTP message") end
    local start, headers = nil, {}
    for line in sub(stream, at, stop + 1):gmatch("(.-)\r\n") do
      if not start then
        start = line
      else
        local name, value = line:match("^([%w-]+):%s*(.*)$")
        headers[name:lower()] = value
      end
    end
    local length = tonumber(headers["content-length"] or 0)
    handle(start, headers, sub(stream, body + 1, body + length))
    at = body + length + 1
  end
end

local function main()
  local truth = { requests = 0, bytes = 0, sum = 0 }
  local capture = make_capture(connections, truth)
  local good, bad = decode(capture, collect)

  local per_client, per_host, paths = {}, {}, {}
  local requests, bytes, sum, missing, repeated, early = 0, 0, 0, 0, 0, 0
  local function add(t, k, n) t[k] = (t[k] or 0) + n end
  local server_names = {}
  for _, f in ipairs(flow_list) do
    repeated, early = repeated + f.repeated, early + f.early
    if next(f.waiting) then error("hole in " .. f.key) end
    http_messages(table.concat(f.parts), function(start, headers, body)
      local path = start:match("^GET (%S+) HTTP/1%.1$")
      if path then
        requests = requests + 1
        server_names[f.dst] = headers.host
        add(paths, headers.host .. path, 1)
      else
        if start:match("^HTTP/%S+ (%d+)") == "404" then missing = missing + 1 end
        bytes, sum = bytes + #body, (sum + checksum(body)) % 1000003
        add(per_client, f.dst, #body)
        add(per_host, f.src, #body)
      end
    end)
  end
  if requests ~= truth.requests or bytes ~= truth.bytes or sum ~= truth.sum then
    error("not what was sent")
  end

  local function top(t, n, name)
    local list = {}
    for k, v in pairs(t) do list[#list + 1] = { k, v } end
    table.sort(list, function(a, b) return a[2] > b[2] or (a[2] == b[2] and a[1] < b[1]) end)
    local out = {}
    for i = 1, math.min(n, #list) do
      out[i] = format("%s (%d)", name and name[list[i][1]] or list[i][1], list[i][2])
    end
    return table.concat(out, ", ")
  end
  print(format("%d bytes, %d packets, %d damaged, %d repeated, %d early, %d flows", #capture, good + bad,
    bad, repeated, early, #flow_list))
  print(format("%d requests, %d not found, %d bytes of content, checksum %d", requests, missing, bytes, sum))
  print("clients: " .. top(per_client, 3))
  print("servers: " .. top(per_host, 5, server_names))
  print("paths:   " .. top(paths, 3))
end

main()
