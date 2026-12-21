-- Configuration handling: parse an INI/TOML-like text (sections, dotted
-- section names, key = value, comments, quoted strings with escapes,
-- integers, floats, booleans, arrays) into nested tables with string
-- patterns, validate it against a schema (types, ranges, required keys,
-- defaults), serialize it back in canonical form and parse that again.

local N = tonumber(arg and arg[1]) or 100  -- number of documents

local format, concat, sort = string.format, table.concat, table.sort
local floor = math.floor

local seed = 4242
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- parser

local unescapes = { n = "\n", t = "\t", r = "\r", ['"'] = '"', ["\\"] = "\\" }

local function parse_string(s, lineno)
  -- s is the text between the quotes
  return (s:gsub("\\(.)", function(c)
    local r = unescapes[c]
    if not r then error(format("line %d: bad escape \\%s", lineno, c)) end
    return r
  end))
end

local parse_value

local function parse_array(body, lineno)
  local arr = {}
  for raw in body:gmatch("[^,]+") do
    local item = raw:match("^%s*(.-)%s*$")
    if item ~= "" then
      arr[#arr + 1] = parse_value(item, lineno)
    end
  end
  return arr
end

function parse_value(v, lineno)
  if v:sub(1, 1) == '"' then
    local body = v:match('^"(.*)"$')
    if not body then error(format("line %d: unterminated string", lineno)) end
    return parse_string(body, lineno)
  elseif v == "true" then
    return true
  elseif v == "false" then
    return false
  elseif v:sub(1, 1) == "[" then
    local body = v:match("^%[(.*)%]$")
    if not body then error(format("line %d: unterminated array", lineno)) end
    return parse_array(body, lineno)
  elseif v:match("^[-+]?%d+$") then
    return tonumber(v)
  elseif v:match("^[-+]?%d+%.%d+$") or v:match("^[-+]?%d+%.?%d*[eE][-+]?%d+$") then
    return tonumber(v)
  end
  error(format("line %d: cannot parse value '%s'", lineno, v))
end

local function strip_comment(line)
  -- a '#' outside of a quoted string starts a comment
  local in_str, i = false, 1
  while i <= #line do
    local c = line:sub(i, i)
    if in_str then
      if c == "\\" then
        i = i + 1
      elseif c == '"' then
        in_str = false
      end
    elseif c == '"' then
      in_str = true
    elseif c == "#" then
      return line:sub(1, i - 1)
    end
    i = i + 1
  end
  return line
end

local function parse(text)
  local root = {}
  local current = root
  local lineno = 0
  for raw in (text .. "\n"):gmatch("(.-)\r?\n") do
    lineno = lineno + 1
    local line = strip_comment(raw):match("^%s*(.-)%s*$")
    if line ~= "" then
      local section = line:match("^%[([%w_%.]+)%]$")
      if section then
        current = root
        for part in section:gmatch("[^%.]+") do
          local t = current[part]
          if t == nil then
            t = {}
            current[part] = t
          elseif type(t) ~= "table" then
            error(format("line %d: '%s' is not a section", lineno, part))
          end
          current = t
        end
      else
        local key, value = line:match("^([%w_%-]+)%s*=%s*(.+)$")
        if not key then
          error(format("line %d: syntax error", lineno))
        end
        if current[key] ~= nil then
          error(format("line %d: duplicate key '%s'", lineno, key))
        end
        current[key] = parse_value(value, lineno)
      end
    end
  end
  return root
end

---------------------------------------------------------------- schema

local schema = {
  server = {
    fields = {
      host = { type = "string", required = true },
      port = { type = "integer", min = 1, max = 65535, required = true },
      workers = { type = "integer", min = 1, max = 256, default = 4 },
      timeout = { type = "number", min = 0, default = 30.0 },
      debug = { type = "boolean", default = false },
      tags = { type = "array", of = "string", default = {} },
    },
  },
  database = {
    fields = {
      driver = { type = "string", required = true,
                 oneof = { postgres = true, mysql = true, sqlite = true } },
      name = { type = "string", required = true },
      pool = { type = "integer", min = 1, max = 1000, default = 10 },
      ratio = { type = "number", min = 0, max = 1, default = 0.5 },
    },
    children = {
      fields = {
        host = { type = "string", required = true },
        port = { type = "integer", min = 1, max = 65535, default = 5432 },
        weight = { type = "integer", min = 0, max = 100, default = 1 },
        readonly = { type = "boolean", default = true },
      },
    },
  },
  cache = {
    children = {
      fields = {
        size = { type = "integer", min = 0, required = true },
        ttl = { type = "number", min = 0, default = 60.0 },
        policy = { type = "string", default = "lru",
                   oneof = { lru = true, lfu = true, fifo = true } },
        enabled = { type = "boolean", default = true },
        keys = { type = "array", of = "integer", default = {} },
      },
    },
  },
}

local function is_integer(v)
  return type(v) == "number" and v == floor(v)
end

local function check_type(v, ty)
  if ty == "integer" then return is_integer(v) end
  if ty == "number" then return type(v) == "number" end
  if ty == "array" then return type(v) == "table" end
  return type(v) == ty
end

local function copy_default(d)
  if type(d) == "table" then
    local t = {}
    for i = 1, #d do t[i] = d[i] end
    return t
  end
  return d
end

local function validate_fields(t, spec, path, errors)
  for key, value in pairs(t) do
    if type(value) ~= "table" or spec.fields[key] then
      local f = spec.fields[key]
      if not f then
        errors[#errors + 1] = path .. "." .. key .. ": unknown key"
      end
    end
  end
  for key, f in pairs(spec.fields) do
    local v = t[key]
    if v == nil then
      if f.required then
        errors[#errors + 1] = path .. "." .. key .. ": missing"
      elseif f.default ~= nil then
        t[key] = copy_default(f.default)
      end
    elseif not check_type(v, f.type) then
      errors[#errors + 1] = path .. "." .. key .. ": expected " .. f.type
    else
      if f.min and v < f.min then
        errors[#errors + 1] = path .. "." .. key .. ": below minimum"
      end
      if f.max and v > f.max then
        errors[#errors + 1] = path .. "." .. key .. ": above maximum"
      end
      if f.oneof and not f.oneof[v] then
        errors[#errors + 1] = path .. "." .. key .. ": invalid choice"
      end
      if f.of then
        for i = 1, #v do
          if not check_type(v[i], f.of) then
            errors[#errors + 1] = format("%s.%s[%d]: expected %s", path, key, i, f.of)
          end
        end
      end
    end
  end
end

local function validate(cfg)
  local errors = {}
  for name, spec in pairs(schema) do
    local t = cfg[name]
    if t == nil then
      if spec.fields then errors[#errors + 1] = name .. ": missing section" end
    else
      if spec.fields then validate_fields(t, spec, name, errors) end
      if spec.children then
        for child, ct in pairs(t) do
          if type(ct) == "table" and not (spec.fields and spec.fields[child]) then
            validate_fields(ct, spec.children, name .. "." .. child, errors)
          end
        end
      end
    end
  end
  for name in pairs(cfg) do
    if not schema[name] then errors[#errors + 1] = name .. ": unknown section" end
  end
  sort(errors)
  return errors
end

---------------------------------------------------------------- serializer

local escapes = { ["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r", ['"'] = '\\"', ["\\"] = "\\\\" }

local function serialize_value(v)
  local tv = type(v)
  if tv == "string" then
    return '"' .. v:gsub('[\n\t\r"\\]', escapes) .. '"'
  elseif tv == "boolean" then
    return v and "true" or "false"
  elseif tv == "number" then
    if v == floor(v) and v > -1e15 and v < 1e15 then
      return format("%d", v)
    end
    return format("%.6f", v)
  elseif tv == "table" then
    local parts = {}
    for i = 1, #v do parts[i] = serialize_value(v[i]) end
    return "[" .. concat(parts, ", ") .. "]"
  end
  error("cannot serialize " .. tv)
end

local function is_section(v)
  return type(v) == "table" and (next(v) == nil or v[1] == nil)
     and next(v) ~= nil
end

local function serialize_section(t, path, out)
  local keys, subs = {}, {}
  for k, v in pairs(t) do
    if is_section(v) then subs[#subs + 1] = k else keys[#keys + 1] = k end
  end
  sort(keys)
  sort(subs)
  if path ~= "" and #keys > 0 then
    out[#out + 1] = "[" .. path .. "]"
  end
  for i = 1, #keys do
    local k = keys[i]
    out[#out + 1] = k .. " = " .. serialize_value(t[k])
  end
  if path ~= "" and #keys > 0 then out[#out + 1] = "" end
  for i = 1, #subs do
    local k = subs[i]
    serialize_section(t[k], path == "" and k or path .. "." .. k, out)
  end
end

local function serialize(cfg)
  local out = {}
  serialize_section(cfg, "", out)
  return concat(out, "\n")
end

---------------------------------------------------------------- generator

local words = { "alpha", "beta", "gamma", "delta", "omega", "node", "edge",
                "east", "west", "primary", "backup", "blue", "green", "red" }

local function word() return words[rand(#words) + 1] end

local function gen_document(doc)
  local L = {}
  local function add(s) L[#L + 1] = s end
  add("# generated configuration " .. doc)
  add("")
  add("[server]")
  add('host = "' .. word() .. "-" .. rand(100) .. '.example.com"   # public name')
  add("port = " .. (1024 + rand(60000)))
  if rand(2) == 0 then add("workers = " .. (1 + rand(64))) end
  if rand(2) == 0 then add("timeout = " .. rand(100) .. "." .. rand(10)) end
  add("debug = " .. (rand(2) == 0 and "true" or "false"))
  local tags = {}
  for i = 1, rand(5) do tags[i] = '"' .. word() .. '"' end
  add("tags = [" .. concat(tags, ", ") .. "]")
  add("")
  add("[database]")
  local drivers = { "postgres", "mysql", "sqlite" }
  add('driver = "' .. drivers[rand(3) + 1] .. '"')
  add('name = "db_' .. word() .. '"')
  add("pool = " .. (1 + rand(200)))
  add("ratio = 0." .. rand(10) .. rand(10))
  for r = 1, 2 + rand(4) do
    add("")
    add("  # replica " .. r)
    add("[database.replica" .. r .. "]")
    add('host = "10.0.' .. rand(256) .. "." .. rand(256) .. '"')
    if rand(3) > 0 then add("port = " .. (5000 + rand(1000))) end
    add("weight = " .. rand(101))
    if rand(2) == 0 then add("readonly = false") end
  end
  for c = 1, 3 + rand(5) do
    add("")
    add("[cache." .. word() .. c .. "]")
    add("size = " .. rand(1000000))
    if rand(2) == 0 then add("ttl = " .. rand(3600) .. ".25") end
    local policies = { "lru", "lfu", "fifo" }
    add('policy = "' .. policies[rand(3) + 1] .. '"')
    local keys = {}
    for i = 1, rand(8) do keys[i] = tostring(rand(1000)) end
    add("keys = [" .. concat(keys, ",") .. "]")
    add('note = "said \\"hi\\"\\tthen\\\\left"  # escaped')
  end
  -- deliberate mistakes, so validation has something to report
  if doc % 3 == 0 then add("[server]") add("port2 = 5") end
  if doc % 4 == 0 then add("[cache.broken]") add("ttl = -1.5") end
  if doc % 5 == 0 then add("[metrics]") add("enabled = true") end
  return concat(L, "\n")
end

---------------------------------------------------------------- main

local function deep_equal(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not deep_equal(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local total_errors, total_bytes, total_lines = 0, 0, 0
local checksum = 0
local error_kinds = {}
for doc = 1, N do
  local text = gen_document(doc)
  for _ = 1, 10 do
    local cfg = parse(text)
    local errors = validate(cfg)
    local out = serialize(cfg)
    -- round trip: the canonical form must parse to the same tree and
    -- serialize to the same text
    local cfg2 = parse(out)
    if not deep_equal(cfg, cfg2) then error("round trip mismatch in document " .. doc) end
    if serialize(cfg2) ~= out then error("serializer not canonical in document " .. doc) end
    text = out
    if _ == 1 then
      total_errors = total_errors + #errors
      for i = 1, #errors do
        local kind = errors[i]:match(": (.*)$")
        error_kinds[kind] = (error_kinds[kind] or 0) + 1
      end
      total_bytes = total_bytes + #out
      local _, nl = out:gsub("\n", "")
      total_lines = total_lines + nl
      for i = 1, #out, 7 do
        checksum = (checksum * 31 + out:byte(i)) % 1000000007
      end
    end
  end
end

local kinds = {}
for k, v in pairs(error_kinds) do kinds[#kinds + 1] = format("%s=%d", k, v) end
sort(kinds)
print(format("config docs=%d bytes=%d lines=%d errors=%d [%s] checksum=%d",
  N, total_bytes, total_lines, total_errors, concat(kinds, ","), checksum))
