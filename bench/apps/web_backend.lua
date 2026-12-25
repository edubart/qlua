--@ other small=250
-- The back end of a to-do web application without the network: a router with path parameters,
-- middleware (logging, auth, rate limit), body validation, a JSON codec and HTML pages.
-- N is the number of requests served.
local n = tonumber(arg and arg[1]) or 22000

---------------------------------------------------------------------- json
local json = {}

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" }
local unescapes = { ['"'] = '"', ["\\"] = "\\", n = "\n", t = "\t" }

local function encode(v, out)
  local t = type(v)
  if t == "string" then
    out[#out + 1] = '"' .. v:gsub('[%c"\\]', escapes) .. '"'
  elseif t == "number" then
    out[#out + 1] = string.format("%.14g", v)
  elseif t == "boolean" then out[#out + 1] = tostring(v)
  elseif v[1] ~= nil or next(v) == nil then
    out[#out + 1] = "["
    for i, item in ipairs(v) do
      if i > 1 then out[#out + 1] = "," end
      encode(item, out)
    end
    out[#out + 1] = "]"
  else
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    out[#out + 1] = "{"
    for i, k in ipairs(keys) do
      if i > 1 then out[#out + 1] = "," end
      encode(k, out)
      out[#out + 1] = ":"
      encode(v[k], out)
    end
    out[#out + 1] = "}"
  end
  return out
end

function json.encode(v) return table.concat(encode(v, {})) end

function json.decode(s)
  local pos = 1
  local value

  local function skip() pos = s:find("%S", pos) or #s + 1 end
  local function str()
    local parts = {}
    pos = pos + 1
    while true do
      local at = s:find('["\\]', pos)
      if not at then error("unterminated string") end
      parts[#parts + 1] = s:sub(pos, at - 1)
      if s:sub(at, at) == '"' then
        pos = at + 1
        return table.concat(parts)
      end
      parts[#parts + 1] = unescapes[s:sub(at + 1, at + 1)]
      pos = at + 2
    end
  end

  function value()
    skip()
    local c = s:sub(pos, pos)
    if c == '"' then return str() end
    if c == "{" or c == "[" then
      local obj, close = {}, c == "{" and "}" or "]"
      pos = pos + 1
      skip()
      if s:sub(pos, pos) == close then pos = pos + 1; return obj end
      while true do
        if c == "{" then
          skip()
          local key = str()
          skip()
          assert(s:sub(pos, pos) == ":", "expected colon")
          pos = pos + 1
          obj[key] = value()
        else
          obj[#obj + 1] = value()
        end
        skip()
        local sep = s:sub(pos, pos)
        pos = pos + 1
        if sep == close then return obj end
        assert(sep == ",", "expected comma")
      end
    end
    local word = s:match("^[%w%.%+%-]+", pos)
    assert(word, "unexpected character")
    pos = pos + #word
    if word == "true" then return true end
    if word == "false" then return false end
    return assert(tonumber(word), "bad literal")
  end

  return value()
end

-- application
local function newRouter()
  local routes, router = {}, {}
  function router:add(method, path, ...)
    local names = {}
    local pattern = "^" .. path:gsub(":(%a+)", function(name)
      names[#names + 1] = name
      return "([^/]+)"
    end) .. "$"
    routes[#routes + 1] = { method = method, pattern = pattern, names = names, chain = { ... } }
  end
  function router:match(method, path)
    for _, route in ipairs(routes) do
      if route.method == method then
        local caps = { path:match(route.pattern) }
        if caps[1] then
          local params = {}
          for i, name in ipairs(route.names) do params[name] = caps[i] end
          return route, params
        end
      end
    end
  end
  return router
end

local db = { users = {}, todos = {}, nextId = 1 }
for i = 1, 40 do
  local name = "user" .. i
  db.users["tok-" .. name] = { name = name, admin = i % 13 == 0, todos = {}, hits = 0 }
end

local clock = 0
local function reply(status, body, kind) return { status = status, body = body, type = kind or "application/json" } end
local function fail(status, message) return reply(status, json.encode({ error = message })) end

local function auth(req, nextStep)
  local token = (req.headers.authorization or ""):match("^Bearer (%S+)$")
  req.user = token and db.users[token]
  if not req.user then return fail(401, "unauthorized") end
  return nextStep()
end

local buckets = {}
local function rateLimit(req, nextStep)
  local b = buckets[req.user.name]
  if not b then
    b = { tokens = 30, at = clock }
    buckets[req.user.name] = b
  end
  b.tokens = math.min(30, b.tokens + (clock - b.at) * 0.05)
  b.at = clock
  if b.tokens < 1 then return fail(429, "slow down") end
  b.tokens = b.tokens - 1
  return nextStep()
end

local function validate(schema)
  return function(req, nextStep)
    local ok, body = pcall(json.decode, req.body)
    if not ok or type(body) ~= "table" then return fail(400, "bad json") end
    for _, rule in ipairs(schema) do
      local v = body[rule.field]
      if v == nil then
        if rule.required then return fail(422, rule.field .. " is required") end
      elseif type(v) ~= rule.type then
        return fail(422, rule.field .. " must be a " .. rule.type)
      elseif rule.max and (rule.type == "string" and #v or v) > rule.max then
        return fail(422, rule.field .. " is too long or large")
      end
    end
    req.data = body
    return nextStep()
  end
end

local function owned(req)
  local todo = db.todos[tonumber(req.params.id)]
  if todo and (todo.owner == req.user.name or req.user.admin) then return todo end
end
local router = newRouter()

router:add("POST", "/todos", auth, rateLimit, validate {
  { field = "title", type = "string", required = true, max = 40 },
  { field = "priority", type = "number", max = 5 },
}, function(req)
  local id = db.nextId
  db.nextId = id + 1
  local todo = { id = id, owner = req.user.name, title = req.data.title, priority = req.data.priority or 3, done = false }
  db.todos[id] = todo
  table.insert(req.user.todos, id)
  return reply(201, json.encode(todo))
end)

router:add("GET", "/todos/:id", auth, rateLimit, function(req)
  local todo = owned(req)
  return todo and reply(200, json.encode(todo)) or fail(404, "not found")
end)

router:add("PATCH", "/todos/:id", auth, rateLimit, validate { { field = "done", type = "boolean", required = true } }, function(req)
  local todo = owned(req)
  if not todo then return fail(404, "not found") end
  todo.done = req.data.done
  return reply(200, json.encode(todo))
end)

router:add("GET", "/users/:name/page", auth, rateLimit, function(req)
  if req.params.name ~= req.user.name and not req.user.admin then return fail(403, "forbidden") end
  local owner = db.users["tok-" .. req.params.name]
  if not owner then return fail(404, "not found") end
  local open = {}
  for _, id in ipairs(owner.todos) do
    local t = db.todos[id]
    if not t.done then open[#open + 1] = t end
  end
  table.sort(open, function(a, b)
    if a.priority ~= b.priority then return a.priority < b.priority end
    return a.id < b.id
  end)
  local html = { "<h1>" .. owner.name .. "</h1>", "<ul>" }
  for i = 1, math.min(#open, 15) do
    local t = open[i]
    local title = t.title:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" })
    html[#html + 1] = ('<li class="p%d"><a href="/todos/%d">%s</a></li>'):format(t.priority, t.id, title)
  end
  html[#html + 1] = "</ul>"
  html[#html + 1] = ("<p>%d open of %d</p>"):format(#open, #owner.todos)
  return reply(200, table.concat(html, "\n"), "text/html")
end)

local function handle(req)
  local route, params = router:match(req.method, req.path)
  if not route then return fail(404, "no route") end
  req.params = params
  local function run(i)
    return route.chain[i](req, function() return run(i + 1) end)
  end
  return run(1)
end

-- simulated traffic
local seed = 90210
local function rand(m)
  seed = seed * 16807 % 2147483647
  return seed % m
end

local verbs = { "buy", "fix", "call", "write", "clean", "plan", "review", "send" }
local things = { "milk", "the roof", "mom", "a \"report\"", "<garage>", "taxes & fees", "tickets", "notes\tlist" }

local function randomRequest()
  local who = 1 + rand(40)
  local headers = { authorization = "Bearer tok-user" .. who }
  if rand(50) == 0 then headers.authorization = "Bearer nope" end
  local kind = rand(20)
  local id = 1 + rand(math.max(1, db.nextId))
  local mine = db.users["tok-user" .. who].todos
  if #mine > 0 and rand(10) < 8 then id = mine[1 + rand(#mine)] end
  if kind < 7 then
    local body = { title = verbs[1 + rand(#verbs)] .. " " .. things[1 + rand(#things)] }
    if rand(2) == 0 then body.priority = 1 + rand(6) end
    if rand(30) == 0 then body.title = body.title:rep(5) end
    local text = json.encode(body)
    if rand(40) == 0 then text = text:sub(1, -3) end
    return { method = "POST", path = "/todos", headers = headers, body = text }
  elseif kind < 11 then
    return { method = "GET", path = "/todos/" .. id, headers = headers }
  elseif kind < 15 then
    return { method = "PATCH", path = "/todos/" .. id, headers = headers, body = json.encode({ done = rand(4) > 0 }) }
  elseif kind < 19 then
    local target = rand(10) == 0 and 1 + rand(42) or who
    return { method = "GET", path = "/users/user" .. target .. "/page", headers = headers }
  end
  return { method = "DELETE", path = "/todos/" .. id, headers = headers }
end

local statuses, bytes, hash = {}, 0, 0
for i = 1, n do
  clock = clock + rand(3)
  local res = handle(randomRequest())
  statuses[res.status] = (statuses[res.status] or 0) + 1
  bytes = bytes + #res.body
  for j = 1, #res.body, 7 do hash = (hash * 131 + res.body:byte(j)) % 2147483647 end
  if res.status == 201 then
    local back = json.decode(res.body)
    assert(json.encode(back) == res.body, "json round trip")
  end
end

local line = {}
for code = 200, 499 do
  if statuses[code] then line[#line + 1] = string.format("%d:%d", code, statuses[code]) end
end
print("status " .. table.concat(line, " "))
print(string.format("todos %d bytes %d hash %d", db.nextId - 1, bytes, hash))
