--@ other small=600
-- An in-memory REST service dispatched with router.lua: N requests (users, projects, tasks,
-- comments, some of them for missing things or unknown paths) are generated as method and
-- URL strings, routed to handlers, and the responses are checked against a shadow count.

-- router.lua 2.1.0, https://luarocks.org/modules/kikito/router (MIT license)
local router = (function()
local router = {
  _VERSION     = 'router.lua v2.1.0',
  _DESCRIPTION = 'A simple router for Lua',
  _LICENSE     = [[
    MIT LICENSE

    * Copyright (c) 2013 Enrique García Cota
    * Copyright (c) 2013 Raimon Grau
    * Copyright (c) 2015 Lloyd Zhou

    Permission is hereby granted, free of charge, to any person obtaining a
    copy of this software and associated documentation files (the
    "Software"), to deal in the Software without restriction, including
    without limitation the rights to use, copy, modify, merge, publish,
    distribute, sublicense, and/or sell copies of the Software, and to
    permit persons to whom the Software is furnished to do so, subject to
    the following conditions:

    The above copyright notice and this permission notice shall be included
    in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
    OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
    MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
    IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
    CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
    TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
    SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
  ]]
}

local COLON_BYTE = string.byte(':', 1)

local function match_one_path(node, path, f)
  for token in path:gmatch("[^/.]+") do
    node[token] = node[token] or {}
    node = node[token]
  end
  node["LEAF"] = f
end

local function resolve(path, node, params)
  local _, _, current_token, path = path:find("([^/.]+)(.*)")
  if not current_token then return node["LEAF"], params end

  for child_token, child_node in pairs(node) do
    if child_token == current_token then
      local f, bindings = resolve(path, child_node, params)
      if f then return f, bindings end
    end
  end

  for child_token, child_node in pairs(node) do
    if child_token:byte(1) == COLON_BYTE then -- token begins with ':'
      local param_name = child_token:sub(2)
      local param_value = params[param_name]
      params[param_name] = current_token or param_value -- store the value in params, resolve tail path

      local f, bindings = resolve(path, child_node, params)
      if f then return f, bindings end

      params[param_name] = param_value -- reset the params table.
    end
  end

  return false
end

local function merge(destination, origin, visited)
  if type(origin) ~= 'table' then return origin end
  if visited[origin] then return visited[origin] end
  if destination == nil then destination = {} end

  for k0,v in pairs(origin) do
    local k = merge(nil, k0, visited) -- makes a copy of k -- changed: 5.5 loop variable is constant
    if destination[k] == nil then
      destination[k] = merge(nil, v, visited)
    end
  end

  return destination
end

local function merge_params(...)
  local params_list = {...}
  local result, visited = {}, {}

  for i=1, #params_list do
    merge(result, params_list[i], visited)
  end

  return result
end

------------------------------ INSTANCE METHODS ------------------------------------
local Router = {}

function Router:resolve(method, path, ...)
  local node   = self._tree[method]
  if not node then return nil, ("Unknown method: %s"):format(method) end
  return resolve(path, node, merge_params(...))
end

function Router:execute(method, path, ...)
  local f,params = self:resolve(method, path, ...)
  if not f then return nil, ('Could not resolve %s %s - %s'):format(method, path, params) end
  return true, f(params)
end

function Router:match(method, path, f)
  if type(method) == 'string' then -- always make the method to table.
    method = {[method] = {[path] = f}}
  end
  for m, routes in pairs(method) do
    for path, f in pairs(routes) do
      if not self._tree[m] then self._tree[m] = {} end
      match_one_path(self._tree[m], path, f)
    end
  end
end

for method in ("get post put delete trace connect options head"):gmatch("%S+") do
  Router[method] = function(self, path, f)     -- Router.get = function(self, path, f)
    return self:match(method:upper(), path, f) --   return self:match('GET', path, f)
  end                                          -- end
end

local router_mt = { __index = Router }

------------------------------ PUBLIC INTERFACE ------------------------------------
router.new = function()
  return setmetatable({ _tree = {} }, router_mt)
end

return router
end)()

-- the program ------------------------------------------------------------
local n = tonumber(arg and arg[1]) or 110000

local seed = 1618
local function rnd(m)
  seed = seed * 48271 % 2147483647
  return seed % m + 1
end

local db = { users = {}, projects = {}, nextUser = 1, nextProject = 1 }

local function respond(status, ...)
  return status, table.concat({ ... }, ";")
end

local function withProject(fn)
  return function(params)
    local project = db.projects[tonumber(params.pid)]
    if not project then return respond(404, "no project " .. params.pid) end
    return fn(project, params)
  end
end

local function withTask(fn)
  return withProject(function(project, params)
    local task = project.tasks[tonumber(params.tid)]
    if not task then return respond(404, "no task " .. params.tid) end
    return fn(task, params, project)
  end)
end

local r = router.new()

r:get("/health", function() return respond(200, "ok") end)

r:post("/users", function(params)
  local id = db.nextUser
  db.nextUser = id + 1
  db.users[id] = { id = id, name = params.name, assigned = 0 }
  return respond(201, "user=" .. id, "name=" .. params.name)
end)

r:get("/users/:uid", function(params)
  local user = db.users[tonumber(params.uid)]
  if not user then return respond(404, "no user") end
  return respond(200, user.name, "assigned=" .. user.assigned)
end)

r:post("/projects", function(params)
  local id = db.nextProject
  db.nextProject = id + 1
  db.projects[id] = { id = id, title = params.name, tasks = {}, count = 0, open = 0 }
  return respond(201, "project=" .. id)
end)

r:get("/projects/:pid", withProject(function(p)
  return respond(200, p.title, p.count .. " tasks", p.open .. " open")
end))

r:match({
  POST = {
    ["/projects/:pid/tasks"] = withProject(function(project, params)
      project.count = project.count + 1
      project.open = project.open + 1
      project.tasks[project.count] = { title = params.title, done = false, comments = {}, votes = 0 }
      return respond(201, "task=" .. project.count)
    end),
    ["/projects/:pid/tasks/:tid/comments"] = withTask(function(task, params)
      task.comments[#task.comments + 1] = params.text
      return respond(201, "comments=" .. #task.comments)
    end),
    ["/projects/:pid/tasks/:tid/vote"] = withTask(function(task, params)
      task.votes = task.votes + (params.dir == "down" and -1 or 1)
      return respond(200, "votes=" .. task.votes)
    end),
  },
  PUT = {
    ["/projects/:pid/tasks/:tid/assignee/:uid"] = withTask(function(task, params)
      local user = db.users[tonumber(params.uid)]
      if not user then return respond(422, "unknown assignee " .. params.uid) end
      if task.assignee then task.assignee.assigned = task.assignee.assigned - 1 end
      task.assignee = user
      user.assigned = user.assigned + 1
      return respond(200, "assignee=" .. user.name)
    end),
    ["/projects/:pid/tasks/:tid/done"] = withTask(function(task, _, project)
      if task.done then return respond(409, "already done") end
      task.done = true
      project.open = project.open - 1
      return respond(200, "open=" .. project.open)
    end),
  },
})

r:get("/projects/:pid/tasks/:tid", withTask(function(task, params)
  return respond(200, task.title, task.done and "done" or "open",
    task.assignee and task.assignee.name or "-", #task.comments, task.votes)
end))

r:delete("/projects/:pid/tasks/:tid/comments/:n", withTask(function(task, params)
  local i = tonumber(params.n)
  if not task.comments[i] then return respond(404, "no comment") end
  table.remove(task.comments, i)
  return respond(204, "left=" .. #task.comments)
end))

r:get("/files/:name.:ext", function(params)
  return respond(200, "file " .. params.name, "type " .. params.ext)
end)

local names = { "ines", "joao", "kim", "lena", "maja", "noor", "omar", "pia" }

local function someId(limit)
  return rnd(limit + 2)
end

local function taskPath()
  local pid = someId(db.nextProject - 1)
  local project = db.projects[pid]
  local tid = someId(project and project.count or 3)
  return "/projects/" .. pid .. "/tasks/" .. tid
end

local generators = {
  { 1, function() return "GET", "/health" end },
  { 3, function() return "POST", "/users", { name = names[rnd(#names)] .. rnd(100) } end },
  { 6, function() return "GET", "/users/" .. someId(db.nextUser - 1) end },
  { 2, function() return "POST", "/projects", { name = "project " .. rnd(1000) } end },
  { 6, function() return "GET", "/projects/" .. someId(db.nextProject - 1) end },
  { 14, function() return "POST", "/projects/" .. someId(db.nextProject - 1) .. "/tasks", { title = "task" .. rnd(9999) } end },
  { 8, function() return "POST", taskPath() .. "/comments", { text = "lgtm " .. rnd(50) } end },
  { 6, function() return "POST", taskPath() .. "/vote", { dir = rnd(3) == 1 and "down" or "up" } end },
  { 8, function() return "PUT", taskPath() .. "/assignee/" .. someId(db.nextUser - 1) end },
  { 6, function() return "PUT", taskPath() .. "/done" end },
  { 14, function() return "GET", taskPath() end },
  { 3, function() return "DELETE", taskPath() .. "/comments/" .. rnd(3) end },
  { 3, function() return "GET", "/files/report" .. rnd(90) .. ".pdf" end },
  { 2, function() return "GET", "/projects/" .. rnd(5) .. "/unknown" end },
  { 1, function() return "PATCH", "/users/1" end },
}

local totalWeight = 0
for _, g in ipairs(generators) do totalWeight = totalWeight + g[1] end

local statuses, bytes, hash, unrouted = {}, 0, 0, 0

for request = 1, n do
  local roll = rnd(totalWeight)
  local make
  for _, g in ipairs(generators) do
    roll = roll - g[1]
    if roll <= 0 then make = g[2] break end
  end
  local method, path, body = make()

  local ok, status, text = r:execute(method, path, body or {}, { request = request })
  if ok then
    statuses[status] = (statuses[status] or 0) + 1
    bytes = bytes + #text
    hash = (hash * 33 + status + #text + text:byte(-1)) % 1000000007
  else
    unrouted = unrouted + 1
    assert(method == "PATCH" or path:find("unknown"), "lost route " .. method .. " " .. path)
  end
end

local tasks, open, assigned, carried = 0, 0, 0, 0
for id = 1, db.nextProject - 1 do
  local p = db.projects[id]
  tasks = tasks + p.count
  local stillOpen = 0
  for _, task in ipairs(p.tasks) do
    if not task.done then stillOpen = stillOpen + 1 end
    if task.assignee then assigned = assigned + 1 end
  end
  assert(stillOpen == p.open, "open counter wrong")
  open = open + stillOpen
end
for id = 1, db.nextUser - 1 do carried = carried + db.users[id].assigned end
assert(carried == assigned, "assignment counters wrong")

local codes = {}
for code in pairs(statuses) do codes[#codes + 1] = code end
table.sort(codes)
local parts = {}
for _, code in ipairs(codes) do parts[#parts + 1] = code .. "x" .. statuses[code] end

print(string.format("requests %d unrouted %d %s", n, unrouted, table.concat(parts, " ")))
print(string.format("users %d projects %d tasks %d open %d assigned %d", db.nextUser - 1, db.nextProject - 1, tasks, open, assigned))
print(string.format("bytes %d hash %d", bytes, hash))
