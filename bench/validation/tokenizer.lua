-- A hand-written lexer for a small C-like scripting language: identifiers
-- and keywords, decimal/hex/float numbers, strings with escapes, one- and
-- two-character operators, line and block comments. Runs over generated
-- source text and counts token kinds, checking positions and values.

local N = tonumber(arg and arg[1]) or 16  -- number of passes

local byte, sub, find, char = string.byte, string.sub, string.find, string.char
local format, concat = string.format, table.concat

local seed = 777
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- lexer

local keywords = {}
for _, k in ipairs({ "fn", "let", "if", "else", "while", "for", "in",
                     "return", "true", "false", "nil", "and", "or", "not",
                     "break", "struct" }) do
  keywords[k] = true
end

local two_char_ops = {
  ["=="] = true, ["!="] = true, ["<="] = true, [">="] = true, ["&&"] = true,
  ["||"] = true, ["->"] = true, ["+="] = true, ["-="] = true, ["::"] = true,
}
local one_char_ops = "+-*/%<>=!&|^~.,;:()[]{}"

local B_0, B_9 = byte("0"), byte("9")
local B_a, B_z, B_A, B_Z = byte("a"), byte("z"), byte("A"), byte("Z")
local B_US, B_QUOTE, B_BSL, B_SLASH, B_STAR = byte("_"), byte('"'), byte("\\"), byte("/"), byte("*")
local B_NL, B_SP, B_TAB, B_CR, B_DOT = byte("\n"), byte(" "), byte("\t"), byte("\r"), byte(".")

local function is_digit(c) return c and c >= B_0 and c <= B_9 end
local function is_ident_start(c)
  return c and ((c >= B_a and c <= B_z) or (c >= B_A and c <= B_Z) or c == B_US)
end
local function is_ident(c) return is_ident_start(c) or is_digit(c) end

local escape_map = { n = "\n", t = "\t", r = "\r", ["\\"] = "\\", ['"'] = '"', ["0"] = "\0" }

local Lexer = {}
Lexer.__index = Lexer

local function new_lexer(src)
  return setmetatable({ src = src, pos = 1, line = 1, len = #src }, Lexer)
end

function Lexer:error(msg)
  error(format("lex error at line %d: %s", self.line, msg), 0)
end

function Lexer:skip_space()
  local src, pos = self.src, self.pos
  while true do
    local c = byte(src, pos)
    if c == B_SP or c == B_TAB or c == B_CR then
      pos = pos + 1
    elseif c == B_NL then
      pos = pos + 1
      self.line = self.line + 1
    elseif c == B_SLASH and byte(src, pos + 1) == B_SLASH then
      local e = find(src, "\n", pos, true)
      pos = e or self.len + 1
    elseif c == B_SLASH and byte(src, pos + 1) == B_STAR then
      local s, e = find(src, "*/", pos + 2, true)
      if not s then self.pos = pos; self:error("unterminated comment") end
      local body = sub(src, pos, e)
      for _ in body:gmatch("\n") do self.line = self.line + 1 end
      pos = e + 1
    else
      break
    end
  end
  self.pos = pos
end

function Lexer:read_string()
  local src, pos = self.src, self.pos + 1
  local parts = {}
  local start = pos
  while true do
    local c = byte(src, pos)
    if c == nil or c == B_NL then
      self:error("unterminated string")
    elseif c == B_QUOTE then
      parts[#parts + 1] = sub(src, start, pos - 1)
      self.pos = pos + 1
      return concat(parts)
    elseif c == B_BSL then
      parts[#parts + 1] = sub(src, start, pos - 1)
      local e = sub(src, pos + 1, pos + 1)
      if e == "x" then
        local hex = sub(src, pos + 2, pos + 3)
        if not find(hex, "^%x%x$") then self:error("bad hex escape") end
        parts[#parts + 1] = char(tonumber(hex, 16))
        pos = pos + 4
      else
        local r = escape_map[e]
        if not r then self:error("bad escape '" .. e .. "'") end
        parts[#parts + 1] = r
        pos = pos + 2
      end
      start = pos
    else
      pos = pos + 1
    end
  end
end

function Lexer:read_number()
  local src, pos = self.src, self.pos
  local s, e = find(src, "^0[xX]%x+", pos)
  if s then
    self.pos = e + 1
    return "int", tonumber(sub(src, pos + 2, e), 16)
  end
  s, e = find(src, "^%d+", pos)
  local kind = "int"
  if byte(src, e + 1) == B_DOT and is_digit(byte(src, e + 2)) then
    local _, e2 = find(src, "^%d+", e + 2)
    e = e2
    kind = "float"
  end
  local _, e3 = find(src, "^[eE][-+]?%d+", e + 1)
  if e3 then
    e = e3
    kind = "float"
  end
  if is_ident_start(byte(src, e + 1)) then
    self.pos = e + 1
    self:error("malformed number")
  end
  self.pos = e + 1
  return kind, tonumber(sub(src, pos, e))
end

-- returns kind, value, line; kind is nil at end of input
function Lexer:next()
  self:skip_space()
  local src, pos = self.src, self.pos
  if pos > self.len then return nil end
  local line = self.line
  local c = byte(src, pos)
  if is_ident_start(c) then
    local e = pos + 1
    while is_ident(byte(src, e)) do e = e + 1 end
    local word = sub(src, pos, e - 1)
    self.pos = e
    if keywords[word] then return "keyword", word, line end
    return "ident", word, line
  elseif is_digit(c) then
    local kind, value = self:read_number()
    return kind, value, line
  elseif c == B_QUOTE then
    return "string", self:read_string(), line
  end
  local two = sub(src, pos, pos + 1)
  if two_char_ops[two] then
    self.pos = pos + 2
    return "op", two, line
  end
  local one = sub(src, pos, pos)
  if find(one_char_ops, one, 1, true) then
    self.pos = pos + 1
    return "op", one, line
  end
  self:error(format("unexpected character '%s'", one))
end

---------------------------------------------------------------- generator

local idents = { "x", "y", "count", "total", "buffer", "index", "node", "left",
                 "right", "value", "result", "acc", "i", "j", "tmp", "name",
                 "player_score", "maxDepth", "item2", "_private" }
local binops = { "+", "-", "*", "/", "%", "==", "!=", "<", "<=", ">", ">=", "&&", "||" }

local function gen_number()
  local r = rand(10)
  if r < 5 then return tostring(rand(1000)) end
  if r < 7 then return format("0x%X", rand(65536)) end
  if r < 9 then return format("%d.%d", rand(100), rand(1000)) end
  return format("%de%d", 1 + rand(9), rand(20))
end

local function gen_string()
  local pieces = { "hello", " world", "\\n", "\\t", "\\\"", "abc", "\\x41", "\\\\", "42", " " }
  local t = {}
  for i = 1, 1 + rand(6) do t[i] = pieces[rand(#pieces) + 1] end
  return '"' .. concat(t) .. '"'
end

local gen_expr
function gen_expr(depth)
  local r = rand(10)
  if depth > 3 or r < 3 then
    local k = rand(3)
    if k == 0 then return idents[rand(#idents) + 1] end
    if k == 1 then return gen_number() end
    return gen_string()
  elseif r < 7 then
    return gen_expr(depth + 1) .. " " .. binops[rand(#binops) + 1] .. " " .. gen_expr(depth + 1)
  elseif r < 8 then
    return "(" .. gen_expr(depth + 1) .. ")"
  elseif r < 9 then
    return idents[rand(#idents) + 1] .. "(" .. gen_expr(depth + 1) .. ", " .. gen_expr(depth + 1) .. ")"
  end
  return idents[rand(#idents) + 1] .. "[" .. gen_expr(depth + 1) .. "]"
end

local function gen_statement(out, indent)
  local pad = string.rep("    ", indent)
  local r = rand(12)
  if r < 4 then
    out[#out + 1] = pad .. "let " .. idents[rand(#idents) + 1] .. " = " .. gen_expr(0) .. ";"
  elseif r < 6 then
    out[#out + 1] = pad .. idents[rand(#idents) + 1] .. " += " .. gen_expr(0) .. ";"
  elseif r < 7 and indent < 3 then
    out[#out + 1] = pad .. "if " .. gen_expr(1) .. " {"
    for _ = 1, 1 + rand(3) do gen_statement(out, indent + 1) end
    out[#out + 1] = pad .. "} else {"
    gen_statement(out, indent + 1)
    out[#out + 1] = pad .. "}"
  elseif r < 8 and indent < 3 then
    out[#out + 1] = pad .. "while " .. gen_expr(1) .. " {"
    for _ = 1, 1 + rand(3) do gen_statement(out, indent + 1) end
    out[#out + 1] = pad .. "}"
  elseif r < 9 then
    out[#out + 1] = pad .. "// " .. idents[rand(#idents) + 1] .. " is updated here"
  elseif r < 10 then
    out[#out + 1] = pad .. "/* block comment\n" .. pad .. "   spanning lines */"
  else
    out[#out + 1] = pad .. "return " .. gen_expr(0) .. ";"
  end
end

local function gen_source(nfuncs)
  local out = {}
  for f = 1, nfuncs do
    out[#out + 1] = "fn " .. idents[rand(#idents) + 1] .. "_" .. f .. "(a, b) -> int {"
    for _ = 1, 3 + rand(8) do gen_statement(out, 1) end
    out[#out + 1] = "}"
    out[#out + 1] = ""
  end
  return concat(out, "\n")
end

---------------------------------------------------------------- main

local source = gen_source(400)
local _, nlines = source:gsub("\n", "")

local counts = {}
local ops = {}
local idsum, strbytes, intsum, floatcount = 0, 0, 0, 0
local last_line = 0
local ntokens = 0
for _ = 1, N do
  local lx = new_lexer(source)
  while true do
    local kind, value, line = lx:next()
    if not kind then break end
    if line < last_line then error("line numbers went backwards") end
    last_line = line
    ntokens = ntokens + 1
    counts[kind] = (counts[kind] or 0) + 1
    if kind == "ident" then
      idsum = idsum + #value
    elseif kind == "string" then
      strbytes = strbytes + #value
    elseif kind == "int" then
      intsum = (intsum + value) % 1000000007
    elseif kind == "float" then
      floatcount = floatcount + 1
    elseif kind == "op" then
      ops[value] = (ops[value] or 0) + 1
    end
  end
  if lx.line ~= nlines + 1 then
    error(format("line count mismatch: %d vs %d", lx.line, nlines + 1))
  end
  last_line = 0
end

-- error handling path: a few malformed inputs must be rejected
local bad = { '"unterminated', "12abc", "x = $", "/* open", '"bad \\q escape"' }
local rejected = 0
for i = 1, #bad do
  local ok = pcall(function()
    local lx = new_lexer(bad[i])
    while lx:next() do end
  end)
  if not ok then rejected = rejected + 1 end
end
assert(rejected == #bad, "malformed input accepted")

local oplist = {}
for k, v in pairs(ops) do oplist[#oplist + 1] = k end
table.sort(oplist)
local opsum = 0
for i, k in ipairs(oplist) do opsum = opsum + i * ops[k] end

print(format("tokenizer passes=%d bytes=%d lines=%d tokens=%d ident=%d keyword=%d int=%d float=%d string=%d op=%d distinct_ops=%d opsum=%d idlen=%d strbytes=%d intsum=%d",
  N, #source, nlines, ntokens, counts.ident or 0, counts.keyword or 0,
  counts.int or 0, counts.float or 0, counts.string or 0, counts.op or 0,
  #oplist, opsum, idsum, strbytes, intsum))
