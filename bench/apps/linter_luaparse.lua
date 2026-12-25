--@ other small=2
-- A linter and formatter for Lua: it parses source files of a project, reports unused locals and mistakes
-- of scope, measures the functions, prints each file again from its syntax tree and parses that text to see
-- that nothing changed.
-- Library: luaparse 0.1.1 by Juntun (MIT), from LuaRocks.

---------------------------------------------------------------------------------------------------
-- The library: luaparse 0.1.1-1, https://luarocks.org/luaparse-0.1.1-1.src.rock
--[==[
MIT License

Copyright (c) 2026 Juntun

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
]==]
---------------------------------------------------------------------------------------------------

-- Each module of the library is a function here; this local function stands in for the real `require`.
local loaders, loaded = {}, {}
local function require(name)
  if loaded[name] == nil then
    if not loaders[name] then error("module '" .. name .. "' not found") end
    loaded[name] = loaders[name](name)
  end
  return loaded[name]
end

loaders["luaparse.lexer"] = function(...)
local byte = string.byte
local chr = string.char
local sub = string.sub
local gsub = string.gsub
local find = string.find
local format = string.format
local floor = math.floor
local table_concat = table.concat
local error = error
local setmetatable = setmetatable
local tonumber = tonumber
local tostring = tostring

-- Public set of token type names returned by every scanner. Callers should
-- treat this exported table as read-only.
local token_types = {
  ["EOF"] = true,
  ["BooleanLiteral"] = true,
  ["NumberLiteral"] = true,
  ["StringLiteral"] = true,
  ["NilLiteral"] = true,
  ["VarargLiteral"] = true,
  ["Keyword"] = true,
  ["Identifier"] = true,
  ["Punctuator"] = true,
  ["Comment"] = true,
}

local feature_profiles = {
  ["5.1"] = {
    identifier_mode = "locale",
  },
  ["LuaJIT"] = {
    identifier_mode = "extended",
    labels = true,
    hex_floats = true,
    binary_numbers = true,
    integer_suffixes = true,
    imaginary_numbers = true,
    hex_escapes = true,
    skip_whitespace_escape = true,
    unicode_escapes = true,
    strict_escapes = true,
  },
  ["5.2"] = {
    identifier_mode = "ascii",
    goto_keyword = true,
    labels = true,
    hex_floats = true,
    hex_escapes = true,
    skip_whitespace_escape = true,
    strict_escapes = true,
  },
  ["5.3"] = {
    identifier_mode = "ascii",
    goto_keyword = true,
    labels = true,
    hex_floats = true,
    hex_escapes = true,
    skip_whitespace_escape = true,
    unicode_escapes = true,
    strict_escapes = true,
    bitwise_operators = true,
    integer_division = true,
  },
  ["5.4"] = {
    identifier_mode = "ascii",
    goto_keyword = true,
    labels = true,
    hex_floats = true,
    hex_escapes = true,
    skip_whitespace_escape = true,
    unicode_escapes = true,
    strict_escapes = true,
    bitwise_operators = true,
    integer_division = true,
  },
  ["5.5"] = {
    identifier_mode = "ascii",
    goto_keyword = true,
    global_keyword = true,
    labels = true,
    hex_floats = true,
    hex_escapes = true,
    skip_whitespace_escape = true,
    unicode_escapes = true,
    strict_escapes = true,
    bitwise_operators = true,
    integer_division = true,
  },
}

-- Keyword keys use a collision-free base-26 encoding. Starting at 1 keeps
-- leading "a" bytes significant even though "a" maps to 0:
--   key = 1
--   key = key * 26 + byte - byte("a") -- for each lowercase byte
-- Identifiers considered here are at most 8 bytes, so every key is an exact
-- integer in Lua's default double-precision number representation.
local keywords = {
  [14174164] = "BooleanLiteral", -- false
  [802936] = "BooleanLiteral", -- true

  [26583] = "NilLiteral", -- nil

  [17917] = "Keyword", -- and
  [12639858] = "Keyword", -- break
  [768] = "Keyword", -- do
  [535188] = "Keyword", -- else
  [361787301] = "Keyword", -- elseif
  [20621] = "Keyword", -- end
  [21337] = "Keyword", -- for
  [255320142545] = "Keyword", -- function
  [572404] = "Keyword", -- goto
  [385477519] = "Keyword", -- global
  [889] = "Keyword", -- if
  [897] = "Keyword", -- in
  [17155539] = "Keyword", -- local
  [26747] = "Keyword", -- not
  [1057] = "Keyword", -- or
  [512993435] = "Keyword", -- repeat
  [513074991] = "Keyword", -- return
  [795769] = "Keyword", -- then
  [21262447] = "Keyword", -- until
  [22063578] = "Keyword", -- while
}

local escaped2char = {
  [97] = "\a",
  [98] = "\b",
  [102] = "\f",
  [110] = "\n",
  [114] = "\r",
  [116] = "\t",
  [118] = "\v",
  [92] = "\\",
  [39] = "'",
  [34] = '"',
}

local function is_identifier_start(c, features)
  if c < 128 then
    -- _ or A-Z or a-z
    return c == 95 or (65 <= c and c <= 90) or (97 <= c and c <= 122)
  end

  local id_mode = features.identifier_mode
  return id_mode == "extended" or (id_mode == "locale" and find(chr(c), "%a"))
end

local function is_digit(c)
  return 48 <= c and c <= 57 -- 0-9
end

local function is_hex_digit(c)
  return (48 <= c and c <= 57) -- 0-9
    or (65 <= c and c <= 70) -- A-F
    or (97 <= c and c <= 102) -- a-f
end

local function is_binary_digit(char) return char == 48 or char == 49 end

-- undefined if is_hex_digit(c) is false
local function hex_digit_value(c)
  if c <= 57 then return c - 48 end -- 0-9
  if c <= 70 then return c - 55 end -- A-F, 55 is string.byte("A") - 10
  return c - 87 -- a-f, 87 is string.byte("a") - 10
end

local function is_identifier_part(c, features)
  if is_digit(c) or is_identifier_start(c, features) then return true end
  return c >= 128
    and features.identifier_mode == "locale"
    and find(chr(c), "%w")
end

local function is_ascii_lower(c)
  return 97 <= c and c <= 122 -- a-z
end

local function is_whitespace(c)
  -- tab, LF, vertical tab, form feed, CR and space
  return 9 <= c and c <= 13 or c == 32
end

local function scan_identifier_keyword(input, index, features)
  local first = byte(input, index)
  local keyword_key = is_ascii_lower(first) and 26 + first - 97 or 0

  for i = index + 1, #input do
    local char = byte(input, i)
    if not is_identifier_part(char, features) then return i, keyword_key end
    if keyword_key ~= 0 then
      if i - index < 8 and is_ascii_lower(char) then
        keyword_key = keyword_key * 26 + char - 97
      else
        keyword_key = 0
      end
    end
  end
  return #input + 1, keyword_key
end

local function skip_whitespaces(input, index)
  for i = index, #input do
    if not is_whitespace(byte(input, i)) then return i end
  end
  return #input + 1
end

local function scan_long_string_opener(input, index)
  local length = #input
  if index > length or byte(input, index) ~= 91 then -- [
    return index
  end

  local i = index + 1
  while i <= length and byte(input, i) == 61 do -- =
    i = i + 1
  end

  return (i <= length and byte(input, i) == 91) and i + 1 or index
end

local function scan_long_string(input, index)
  local i = scan_long_string_opener(input, index)
  if i == index then return index end

  local length = #input
  local level = i - index - 2 -- level is the number of "=" in the opener

  while i <= length do
    if byte(input, i) == 93 then -- ]
      local j = i + 1
      local n = 0

      while n < level and j <= length and byte(input, j) == 61 do -- =
        j = j + 1
        n = n + 1
      end

      if n == level and j <= length and byte(input, j) == 93 then -- ]
        return j + 1
      end

      i = j
    else
      i = i + 1
    end
  end

  return index, "malformed long string"
end

local function long_string_value(input, index, end_ind)
  local content_start = scan_long_string_opener(input, index)
  local level = content_start - index - 2
  local content = sub(input, content_start, end_ind - level - 3)

  local first = byte(content, 1)
  if first == 10 or first == 13 then -- newline or carriage return
    local second = byte(content, 2)
    local another = first == 10 and 13 or 10
    content = sub(content, second == another and 3 or 2)
  end

  -- Lua normalizes LF, CR, CRLF and LFCR to a single LF.
  content = gsub(content, "\r\n", "\n")
  content = gsub(content, "\n\r", "\n")
  return gsub(content, "\r", "\n")
end

-- in a quoted string, a character is used as-is if it is not
-- corresponding quote, backslash, newline, and carriage return
local function is_as_is_char(char, quote)
  return char ~= quote and char ~= 92 and char ~= 10 and char ~= 13
end

-- encode a unicode codepoint as UTF-8 sequences string
local function encode_utf8_impl(codepoint)
  if codepoint <= 0x7f then
    return chr(codepoint)
  elseif codepoint <= 0x7ff then
    return chr(0xc0 + floor(codepoint / 0x40), 0x80 + codepoint % 0x40)
  elseif codepoint <= 0xffff then
    return chr(
      0xe0 + floor(codepoint / 0x1000),
      0x80 + floor(codepoint / 0x40) % 0x40,
      0x80 + codepoint % 0x40
    )
  elseif codepoint <= 0x1fffff then
    return chr(
      0xf0 + floor(codepoint / 0x40000),
      0x80 + floor(codepoint / 0x1000) % 0x40,
      0x80 + floor(codepoint / 0x40) % 0x40,
      0x80 + codepoint % 0x40
    )
  elseif codepoint <= 0x3ffffff then
    return chr(
      0xf8 + floor(codepoint / 0x1000000),
      0x80 + floor(codepoint / 0x40000) % 0x40,
      0x80 + floor(codepoint / 0x1000) % 0x40,
      0x80 + floor(codepoint / 0x40) % 0x40,
      0x80 + codepoint % 0x40
    )
  end
  return chr(
    0xfc + floor(codepoint / 0x40000000),
    0x80 + floor(codepoint / 0x1000000) % 0x40,
    0x80 + floor(codepoint / 0x40000) % 0x40,
    0x80 + floor(codepoint / 0x1000) % 0x40,
    0x80 + floor(codepoint / 0x40) % 0x40,
    0x80 + codepoint % 0x40
  )
end

local runtime_version = tonumber(_VERSION:match("Lua 5%.(%d+)"))
local encode_utf8 = runtime_version ~= nil
    and runtime_version > 3
    and utf8
    and utf8.char
  or encode_utf8_impl

-- to scan a lua '\u{XXX}' unicode escape,
-- when valid, return index past close brace and utf8 byte sequence string
-- when invalid, return `index` and an error message
local function scan_unicode_escape(input, index, need_value)
  local length = #input
  local i = index + 1
  if i > length or byte(input, i) ~= 123 then -- {
    return index, "missing opening brace in unicode escape"
  end

  i = i + 1
  local codepoint = 0
  while i <= length do
    local char = byte(input, i)
    if not is_hex_digit(char) then break end
    codepoint = codepoint * 16 + hex_digit_value(char)
    if codepoint >= 0x80000000 then return index, "unicode escape too large" end
    i = i + 1
  end

  if i > length or byte(input, i) ~= 125 then -- }
    return index, "missing closing brace in unicode escape"
  end
  if i <= index + 2 then return index, "unicode escape cannot be empty" end

  return i + 1, need_value and encode_utf8(codepoint) or ""
end

-- there are 3 cases:
-- 1. invalid quoted string literal, return index, reason
-- 2. need_value is true,
--   return index after close quote character, string value of the quoted string
-- 3. need_value is false,
--   return index after close quote character and empty string (for consistency)
local function scan_quote_string(input, index, need_value, features)
  local quote = byte(input, index)
  local length = #input
  local values = need_value and {} or nil
  local i = index + 1

  while i <= length do
    local char = byte(input, i)
    if char == quote then
      return i + 1, values and table_concat(values) or ""
    elseif char == 92 then -- the escape character
      i = i + 1
      if i > length then return index, "escape character at end of input" end
      local escaped = byte(input, i)
      local single_escaped = escaped2char[escaped]
      if single_escaped ~= nil then
        if values then values[#values + 1] = single_escaped end
        i = i + 1
      elseif escaped == 10 or escaped == 13 then -- newline or carriage return
        if i >= length then break end
        -- lua normalizes LF, CR, CRLF and LFCR to a single LF
        if values then values[#values + 1] = "\n" end
        local another = escaped == 10 and 13 or 10
        i = i + (byte(input, i + 1) == another and 2 or 1)
      elseif is_digit(escaped) then
        -- scan digits but at most 3 characters
        local j = i + 1
        local value = escaped - 48
        while j <= length and j < i + 3 do
          local j_char = byte(input, j)
          if not is_digit(j_char) then break end
          value = value * 10 + j_char - 48
          j = j + 1
        end
        if value > 255 then return index, "decimal escape too large" end
        if values then values[#values + 1] = chr(value) end
        i = j
      elseif escaped == 120 and features.hex_escapes then -- x
        if
          i + 2 > length
          or not is_hex_digit(byte(input, i + 1))
          or not is_hex_digit(byte(input, i + 2))
        then
          return index, "hexadecimal digit expected"
        end
        local value = hex_digit_value(byte(input, i + 1)) * 16
          + hex_digit_value(byte(input, i + 2))
        if values then values[#values + 1] = chr(value) end
        i = i + 3
      elseif escaped == 122 and features.skip_whitespace_escape then -- z
        i = skip_whitespaces(input, i + 1)
      elseif escaped == 117 and features.unicode_escapes then -- u
        local next_index, value_or_err = scan_unicode_escape(input, i, values)
        if next_index == i then return index, value_or_err end
        if values then values[#values + 1] = value_or_err end
        i = next_index
      elseif features.strict_escapes then
        return index, "invalid escape sequence"
      else
        if values then values[#values + 1] = chr(escaped) end
        i = i + 1
      end
    elseif char == 10 or char == 13 then -- newline or carriage return
      break
    else
      if values then
        local j = i + 1
        while j <= length and is_as_is_char(byte(input, j), quote) do
          j = j + 1
        end
        if j > length then break end
        values[#values + 1] = sub(input, i, j - 1)
        i = j
      else
        i = i + 1
      end
    end
  end

  return index, "unfinished string"
end

local function scan_digits(input, index, is_valid_digit)
  for i = index, #input do
    if not is_valid_digit(byte(input, i)) then return i end
  end
  return #input + 1
end

local function scan_mantissa(input, index, is_valid_digit)
  local integer_end = scan_digits(input, index, is_valid_digit)
  local i = integer_end
  local has_radix_point = i <= #input and byte(input, i) == 46 -- .
  if has_radix_point then i = scan_digits(input, i + 1, is_valid_digit) end

  -- Require at least one digit on either side of the radix point.
  if integer_end == index and i <= index + 1 then return index, false end
  return i, has_radix_point
end

local function scan_exponent(input, index, upper, lower)
  if index > #input then return index end
  local marker = byte(input, index)
  if marker ~= upper and marker ~= lower then return index end

  local i = index + 1
  if i <= #input then
    local char = byte(input, i)
    if char == 43 or char == 45 then i = i + 1 end -- "+" or "-"
  end

  -- Leave an unfinished exponent for the malformed-number boundary check.
  if i > #input or not is_digit(byte(input, i)) then return index end
  return scan_digits(input, i, is_digit)
end

local function starts_with_0(input, index, upper, lower)
  if index >= #input or byte(input, index) ~= 48 then -- "0"
    return false
  end

  local second = byte(input, index + 1)
  return second == lower or second == upper
end

local function is_number_continuation(s, index, features)
  if index > #s then return false end
  local char = byte(s, index)
  -- . or identifier part (digit or letter or underscore)
  return char == 46 or is_identifier_part(char, features)
end

local function scan_integer_suffix(input, index)
  local first = byte(input, index)
  if first == 85 or first == 117 then -- "U" or "u"
    local second = byte(input, index + 1)
    local third = byte(input, index + 2)
    if
      (second == 76 or second == 108) -- "L" or "l"
      and (third == 76 or third == 108)
    then
      return index + 3
    end
  elseif first == 76 or first == 108 then -- "L" or "l"
    local second = byte(input, index + 1)
    if second == 76 or second == 108 then return index + 2 end
  end
  return index
end

local function scan_number(input, index, features)
  local i, has_fraction

  if starts_with_0(input, index, 88, 120) then -- "0x" or "0X"
    local mantissa_start = index + 2
    if features.hex_floats then
      local mantissa_end, has_radix_point =
        scan_mantissa(input, mantissa_start, is_hex_digit)
      if mantissa_end == mantissa_start then return index end
      i = scan_exponent(input, mantissa_end, 80, 112) -- "P" or "p"
      has_fraction = has_radix_point or i > mantissa_end
    else
      i = scan_digits(input, mantissa_start, is_hex_digit)
      if i == mantissa_start then return index end
    end
  elseif starts_with_0(input, index, 66, 98) then -- "0b" or "0B"
    if not features.binary_numbers then return index end
    local digit_start = index + 2
    i = scan_digits(input, digit_start, is_binary_digit)
    if i == digit_start then return index end
    has_fraction = false
  else
    local mantissa_end, has_radix_point = scan_mantissa(input, index, is_digit)
    if mantissa_end == index then return index end
    i = scan_exponent(input, mantissa_end, 69, 101) -- "E" or "e"
    has_fraction = has_radix_point or i > mantissa_end
  end

  local has_imaginary = false
  if features.imaginary_numbers then
    local char = byte(input, i)
    if char == 73 or char == 105 then -- "I" or "i"
      i = i + 1
      has_imaginary = true
    end
  end
  return (has_fraction or has_imaginary or not features.integer_suffixes) and i
    or scan_integer_suffix(input, i)
end

local function scan_comment(input, index)
  local length = #input
  if
    index >= length
    or byte(input, index) ~= 45 -- -
    or byte(input, index + 1) ~= 45 -- -
  then
    return index
  end

  local comment_start = index + 2
  local long_comment_end, long_string_error =
    scan_long_string(input, comment_start)
  if long_string_error ~= nil then return index, "malformed long comment" end
  if long_comment_end > comment_start then return long_comment_end end

  for i = comment_start, length do
    local char = byte(input, i)
    -- \n or \r
    if char == 10 or char == 13 then return i end
  end
  return length + 1
end

local function scan_punctuator(input, index, features)
  local length = #input
  if index > length then return index end

  local first = byte(input, index)
  local second = index < length and byte(input, index + 1) or -1
  if
    (first == 61 and second == 61) -- ==
    or (first == 126 and second == 61) -- ~=
    or (first == 60 and second == 61) -- <=
    or (first == 62 and second == 61) -- >=
    or (first == 46 and second == 46) -- ..
    or (features.labels and first == 58 and second == 58) -- ::
    or (features.bitwise_operators and first == 60 and second == 60) -- <<
    or (features.bitwise_operators and first == 62 and second == 62) -- >>
    or (features.integer_division and first == 47 and second == 47) -- //
  then
    return index + 2
  end

  if
    first == 43 -- +
    or first == 45 -- -
    or first == 42 -- *
    or first == 47 -- /
    or first == 37 -- %
    or first == 94 -- ^
    or first == 35 -- #
    or first == 60 -- <
    or first == 62 -- >
    or first == 61 -- =
    or first == 40 -- (
    or first == 41 -- )
    or first == 123 -- {
    or first == 125 -- }
    or first == 91 -- [
    or first == 93 -- ]
    or first == 59 -- ;
    or first == 58 -- :
    or first == 44 -- ,
    or first == 46 -- .
    or (features.bitwise_operators and first == 38) -- &
    or (features.bitwise_operators and first == 124) -- |
    or (features.bitwise_operators and first == 126) -- ~
  then
    return index + 1
  end

  return index
end

local function scan_vararg(input, index)
  return (
    index + 2 <= #input
    and byte(input, index) == 46 -- "."
    and byte(input, index + 1) == 46
    and byte(input, index + 2) == 46
  )
      and index + 3
    or index
end

local function scan_token(features, input, index)
  local length = #input
  if index > length then return "EOF", index end
  local first = byte(input, index)
  if is_whitespace(first) then
    index = skip_whitespaces(input, index + 1)
    if index > length then return "EOF", index end
    first = byte(input, index)
  end

  -- dispatch based on first character
  if is_identifier_start(first, features) then
    local end_ind, keyword_key = scan_identifier_keyword(input, index, features)
    if end_ind - index > 8 or keyword_key == 0 then
      return "Identifier", end_ind
    end
    local t = keywords[keyword_key]
    if keyword_key == 572404 and not features.goto_keyword then t = nil end
    if keyword_key == 385477519 and not features.global_keyword then t = nil end
    if t == nil then t = "Identifier" end
    return t, end_ind
  elseif is_digit(first) then
    -- because plain decimal-integer is most common, make it a fast path
    local end_ind = index + 1
    while end_ind <= length and is_digit(byte(input, end_ind)) do
      end_ind = end_ind + 1
    end
    if not is_number_continuation(input, end_ind, features) then
      return "NumberLiteral", end_ind
    end

    end_ind = scan_number(input, index, features)
    if end_ind == index or is_number_continuation(input, end_ind, features) then
      return format("malformed number near %d", index), index
    end
    return "NumberLiteral", end_ind
  elseif first == 46 then -- .
    local end_ind = scan_vararg(input, index)
    if end_ind > index then return "VarargLiteral", end_ind end

    end_ind = scan_number(input, index, features)
    if end_ind > index then
      if is_number_continuation(input, end_ind, features) then
        return format("malformed number near %d", index), index
      end
      return "NumberLiteral", end_ind
    end

    end_ind = scan_punctuator(input, index, features)
    if end_ind > index then return "Punctuator", end_ind end
    return format("unknown token after . near %d", index), index
  elseif first == 45 then -- -
    local end_ind, comment_error = scan_comment(input, index)
    if comment_error ~= nil then
      return format("%s near %d", comment_error, index), index
    end
    if end_ind > index then return "Comment", end_ind end
    return "Punctuator", scan_punctuator(input, index, features)
  elseif first == 91 then -- [
    local second = index < length and byte(input, index + 1) or -1
    if second == 91 or second == 61 then -- [ or =
      local end_ind, long_string_error = scan_long_string(input, index)
      if long_string_error ~= nil then
        return format("%s near %d", long_string_error, index), index
      end
      if end_ind > index then return "StringLiteral", end_ind end
    end
    return "Punctuator", scan_punctuator(input, index, features)
  elseif first == 34 or first == 39 then -- " or '
    local end_ind = scan_quote_string(input, index, false, features)
    if end_ind > index then return "StringLiteral", end_ind end
    return format("malformed string near %d", index), index
  else
    local end_ind = scan_punctuator(input, index, features)
    if end_ind > index then return "Punctuator", end_ind end
    return format("unknown token near %d", index), index
  end
end

local function scan_token_value(features, input, index)
  local length = #input
  if index > length then return "EOF", index end
  local first = byte(input, index)
  if is_whitespace(first) then
    index = skip_whitespaces(input, index + 1)
    if index > length then return "EOF", index end
    first = byte(input, index)
  end

  if first == 34 or first == 39 then -- " or '
    local end_ind, value = scan_quote_string(input, index, true, features)
    if end_ind > index then return "StringLiteral", end_ind, value end
    return format("malformed string near %d", index), index
  elseif first == 91 then -- [
    local end_ind, long_string_error = scan_long_string(input, index)
    if long_string_error ~= nil then
      return format("%s near %d", long_string_error, index), index
    end
    if end_ind > index then
      return "StringLiteral", end_ind, long_string_value(input, index, end_ind)
    end
  end

  local t, end_ind = scan_token(features, input, index)
  if not token_types[t] or t == "EOF" then return t, end_ind end

  local value = sub(input, index, end_ind - 1)
  if t == "NumberLiteral" then
    value = tonumber(value)
    if value == nil then
      return format("unsupported number value near %d", index), index
    end
  elseif t == "BooleanLiteral" then
    value = first == 116 -- true starts with "t"
  end
  return t, end_ind, value
end

local lexer_methods = {}
local lexer_mt = { __index = lexer_methods, __metatable = false }

local stateful_lexer_methods = {}
local stateful_lexer_mt = {
  __index = stateful_lexer_methods,
  __metatable = false,
}
--- Scan one token after any leading whitespace at the one-based byte `index`.
--- Returns its type and exclusive end index, or an error string and `index`.
--- Runs in O(k) time and O(1) auxiliary space, where k is the number of bytes
--- in the skipped whitespace and token.
function lexer_methods:scan_token(input, index)
  return scan_token(self._features, input, index)
end

--- Scan and decode one token after leading whitespace at the byte `index`.
--- Returns its type, exclusive end index, and value; lexical failures return
--- an error string and `index`. Runs in O(k) time and O(k) space for a decoded
--- string value, where k is the skipped whitespace and token length.
function lexer_methods:scan_token_value(input, index)
  return scan_token_value(self._features, input, index)
end

-- Count logical line breaks in the half-open range [start_ind, end_ind).
-- Lua treats CRLF and LFCR pairs as one line break.
local function advance_line(input, start_ind, end_ind, line)
  local index = start_ind
  while index < end_ind do
    local char = byte(input, index)
    if char == 10 or char == 13 then
      local next_char = byte(input, index + 1)
      if
        index + 1 < end_ind
        and (next_char == 10 or next_char == 13)
        and next_char ~= char
      then
        index = index + 1
      end
      line = line + 1
    end
    index = index + 1
  end
  return line
end

local function scan_token_info(features, input, index, line)
  local start_ind = index
  if start_ind <= #input and is_whitespace(byte(input, start_ind)) then
    start_ind = skip_whitespaces(input, start_ind + 1)
  end
  local token_line = advance_line(input, index, start_ind, line)

  local token_type, end_ind = scan_token(features, input, index)
  if not token_types[token_type] then error(token_type, 3) end

  if token_type == "EOF" then
    return {
      type = "EOF",
      raw = "",
      start = start_ind,
      finish = end_ind,
      line = token_line,
    }
  end

  local raw = sub(input, start_ind, end_ind - 1)
  local value = raw
  if token_type == "StringLiteral" then
    local first = byte(input, start_ind)
    if first == 34 or first == 39 then
      local value_end
      value_end, value = scan_quote_string(input, start_ind, true, features)
      if value_end == start_ind then
        error("malformed string near " .. start_ind, 3)
      end
    else
      value = long_string_value(input, start_ind, end_ind)
    end
  elseif token_type == "NumberLiteral" then
    value = tonumber(raw)
  elseif token_type == "BooleanLiteral" then
    value = byte(raw, 1) == 116
  elseif token_type == "NilLiteral" or token_type == "EOF" then
    value = nil
  end

  return {
    type = token_type,
    raw = raw,
    value = value,
    start = start_ind,
    finish = end_ind,
    line = token_line,
  }
end

local function stateful_scan(self)
  if self._cached_token ~= nil then return self._cached_token end
  local token =
    scan_token_info(self._features, self._input, self._index, self._line)
  self._cached_token = token
  return token
end

--- Return the next token without consuming it, raising on a lexical error.
--- The first call for a token takes O(k) time and O(k) output/cache space;
--- subsequent peeks of that token take O(1) time.
function stateful_lexer_methods:peek() return stateful_scan(self) end

--- Return and consume the next token, raising on a lexical error.
--- Runs in O(k) time and O(k) output space for the consumed source span.
function stateful_lexer_methods:next()
  local token = stateful_scan(self)
  self._line = advance_line(self._input, self._index, token.finish, self._line)
  self._index = token.finish
  if token.type ~= "EOF" then self._cached_token = nil end
  return token
end

--- Consume the next token only if its type equals `expected_type`.
--- A mismatch raises without consuming it. Complexity is the same as `next`.
function stateful_lexer_methods:typed_next(expected_type)
  local token = self:peek()
  if token.type ~= expected_type then
    error(
      format(
        "expected token type '%s', got '%s'",
        tostring(expected_type),
        token.type
      ),
      2
    )
  end
  return self:next()
end

--- Create a version-configured stateless lexer.
--- `options.lua_version` defaults to `"5.1"`. Runs in O(1) time and space.
local function new(options)
  options = options or {}
  local lua_version = options.lua_version or "5.1"
  local features = feature_profiles[lua_version]
  if features == nil then
    error(format("unsupported Lua version '%s'", tostring(lua_version)), 2)
  end
  return setmetatable(
    { lua_version = lua_version, _features = features },
    lexer_mt
  )
end

--- Create a stateful lexer over `input`, initially positioned at byte one.
--- `options.lua_version` defaults to `"5.1"`. Construction takes O(1) time
--- and space and retains a reference to the input string.
local function from_string(input, options)
  if type(input) ~= "string" then error("input must be a string", 2) end
  options = options or {}
  local lua_version = options.lua_version or "5.1"
  local features = feature_profiles[lua_version]
  if features == nil then
    error(format("unsupported Lua version '%s'", tostring(lua_version)), 2)
  end
  return setmetatable({
    lua_version = lua_version,
    _features = features,
    _input = input,
    _index = 1,
    _line = 1,
  }, stateful_lexer_mt)
end

return {
  token_types = token_types,
  new = new,
  from_string = from_string,
}
end

loaders["luaparse.parser"] = function(...)
local lexer = require("luaparse.lexer")
local format = string.format
local table_remove = table.remove
local error = error
local setmetatable = setmetatable
local type = type
local tostring = tostring

-- FOLLOW(block) is {end, else, elseif, until, EOF}
local function is_block_follow(token)
  if token.type == "Keyword" then
    local raw = token.raw
    return raw == "end" or raw == "else" or raw == "elseif" or raw == "until"
  end
  return token.type == "EOF"
end

local function node(node_type, fields)
  fields = fields or {}
  fields.type = node_type
  return fields
end

local function syntax_error(token, message)
  error(format("%s near byte %d", message, token.start), 0)
end

local parser_methods = {}
local parser_mt = { __index = parser_methods, __metatable = false }

-- read tokens until the next non-comment token, retaining every token in source
-- order and anchoring skipped comments to their neighboring significant tokens
function parser_methods:read_significant()
  while true do
    local token = self.scanner:next()
    local token_index = #self.tokens + 1
    self.tokens[token_index] = token
    if token.type ~= "Comment" then
      if token.type ~= "EOF" then
        local pending_comments = self.pending_comments
        local pending_count = #pending_comments
        if pending_count ~= 0 then
          for i = 1, pending_count do
            pending_comments[i].next_token = token_index
          end
          self.pending_comments = {}
        end
        self.previous_significant = token_index
      end
      return token
    end

    local raw = token.raw
    local comment = node("Comment", {
      raw = raw,
      -- the pattern is lua version of '^--\[=*\[',
      -- which is beginning of a multiline comment
      multiline = raw:find("^%-%-%[=*%[") ~= nil,
      previous_token = self.previous_significant,
    })
    self.comments[#self.comments + 1] = comment
    self.pending_comments[#self.pending_comments + 1] = comment
  end
end

function parser_methods:peek(offset)
  offset = offset or 1
  while #self.lookahead < offset do
    self.lookahead[#self.lookahead + 1] = self:read_significant()
  end
  return self.lookahead[offset]
end

function parser_methods:next()
  local token = self:peek()
  table_remove(self.lookahead, 1)
  self.last_consumed = token
  return token
end

function parser_methods:is_token(token_type, value)
  local token = self:peek()
  return token.type == token_type and (value == nil or token.raw == value)
end

-- consume the current token and return true when its type and optional raw
-- value match; otherwise leave the token unconsumed and return false
function parser_methods:consume(token_type, value)
  if not self:is_token(token_type, value) then return false end
  self:next()
  return true
end

-- consume and return a required token, raising a syntax error at the current
-- token without consuming it when its type or optional raw value does not match
function parser_methods:expect(token_type, value)
  local token = self:peek()
  if token.type ~= token_type or (value ~= nil and token.raw ~= value) then
    local expected = value and format("'%s'", value)
      or format("token type '%s'", token_type)
    syntax_error(token, format("expected %s, got '%s'", expected, token.raw))
  end
  return self:next()
end

function parser_methods:expect_identifier()
  local token = self:expect("Identifier")
  return node("Identifier", { name = token.raw, line = token.line })
end

-- expression parsing methods

-- explist ::= {exp ','} exp
function parser_methods:parse_expression_list()
  local expressions = { self:parse_expression() }
  while self:consume("Punctuator", ",") do
    expressions[#expressions + 1] = self:parse_expression()
  end
  return expressions
end

function parser_methods:has_line_break_before(token)
  local previous = self.last_consumed
  if previous == nil then return false end

  -- Token ranges are one-based and half-open. Check the source gap between
  -- the previously consumed token and the token about to be consumed.
  for i = previous.finish, token.start - 1 do
    local char = self.source:byte(i)
    if char == 10 or char == 13 then return true end
  end
  return false
end

-- args ::= '(' [explist] ')' | tableconstructor | String
function parser_methods:parse_arguments()
  if self:is_token("Punctuator", "(") then
    local opening = self:peek()
    if
      self.features.reject_newline_before_call_parenthesis
      and self:has_line_break_before(opening)
    then
      syntax_error(opening, "ambiguous syntax (function call or new statement)")
    end
    self:next()

    local arguments = {}
    if not self:is_token("Punctuator", ")") then
      arguments = self:parse_expression_list()
    end
    self:expect("Punctuator", ")")
    return arguments
  elseif self:is_token("Punctuator", "{") then
    return { self:parse_table() }
  elseif self:is_token("StringLiteral") then
    local token = self:next()
    return { node("StringLiteral", { raw = token.raw, value = token.value }) }
  end
  syntax_error(self:peek(), "expected function arguments")
end

local function is_arguments_begin(token)
  local token_type = token.type
  local raw = token.raw
  return token_type == "StringLiteral"
    or token_type == "Punctuator" and (raw == "(" or raw == "{")
end

-- prefixexp ::= var | functioncall | '(' exp ')'
-- var ::= Name | prefixexp '[' exp ']' | prefixexp '.' Name
-- functioncall ::= prefixexp args | prefixexp ':' Name args
--
-- after substituting var and functioncall:
-- prefixexp ::= Name
--             | '(' exp ')'
--             | prefixexp '[' exp ']'
--             | prefixexp '.' Name
--             | prefixexp args
--             | prefixexp ':' Name args
--
-- after eliminating direct left recursion:
-- prefixexp ::= (Name | '(' exp ')') {suffixexp}
-- suffixexp ::= '[' exp ']' | '.' Name | args | ':' Name args
function parser_methods:parse_prefix_expression()
  local base
  if self:is_token("Identifier") then
    base = self:expect_identifier()
  elseif self:consume("Punctuator", "(") then
    local expression = self:parse_expression()
    base = node("ParenthesizedExpression", { expression = expression })
    self:expect("Punctuator", ")")
  else
    syntax_error(self:peek(), "expected prefix expression")
  end

  -- suffixes
  while true do
    if self:consume("Punctuator", "[") then
      local index = self:parse_expression()
      self:expect("Punctuator", "]")
      base = node("IndexExpression", { base = base, index = index })
    elseif self:consume("Punctuator", ".") then
      local name = self:expect_identifier()
      base = node(
        "MemberExpression",
        { base = base, identifier = name, indexer = "." }
      )
    elseif self:consume("Punctuator", ":") then
      local name = self:expect_identifier()
      local member = node(
        "MemberExpression",
        { base = base, identifier = name, indexer = ":" }
      )
      local arguments = self:parse_arguments()
      base = node("CallExpression", { base = member, arguments = arguments })
    elseif is_arguments_begin(self:peek()) then
      local arguments = self:parse_arguments()
      base = node("CallExpression", { base = base, arguments = arguments })
    else
      return base
    end
  end
end

-- tableconstructor ::= '{' [fieldlist] '}'
-- fieldlist ::= field {fieldsep field} [fieldsep]
-- field ::= '[' exp ']' '=' exp | Name '=' exp | exp
-- fieldsep ::= ',' | ';'
function parser_methods:parse_table()
  self:expect("Punctuator", "{")
  local fields = {}
  while not self:is_token("Punctuator", "}") do
    local field
    if self:consume("Punctuator", "[") then
      -- field ::= '[' exp ']' '=' exp
      local key = self:parse_expression()
      self:expect("Punctuator", "]")
      self:expect("Punctuator", "=")
      local value = self:parse_expression()
      field = node("TableKey", { key = key, value = value })
    else
      -- field ::= Name '=' exp | exp
      -- because '=' is not in follow set of `field`,
      -- seeing a '=' unambiguously selects Name '=' exp
      local expression = self:parse_expression()
      if self:consume("Punctuator", "=") then
        if expression.type ~= "Identifier" then
          syntax_error(self:peek(), "expected identifier table key")
        end
        local value = self:parse_expression()
        field = node("TableKeyString", { key = expression, value = value })
      else
        field = node("TableValue", { value = expression })
      end
    end
    fields[#fields + 1] = field
    if
      not self:consume("Punctuator", ",")
      and not self:consume("Punctuator", ";")
    then
      break
    end
  end
  self:expect("Punctuator", "}")
  return node("TableConstructorExpression", { fields = fields })
end

-- funcbody ::= '(' [parlist] ')' block end
-- parlist ::= namelist [',' varargparam] | varargparam
-- varargparam ::= '...' [Name]
function parser_methods:parse_function_body(identifier, scope)
  self:expect("Punctuator", "(")
  local parameters = {}
  if not self:is_token("Punctuator", ")") then
    repeat
      if self:consume("VarargLiteral") then
        local line = self.last_consumed.line
        local vararg_name
        if self.features.named_varargs and self:is_token("Identifier") then
          vararg_name = self:expect_identifier()
        end
        parameters[#parameters + 1] =
          node("VarargParameter", { identifier = vararg_name, line = line })
        break
      end
      parameters[#parameters + 1] = self:expect_identifier()
    until not self:consume("Punctuator", ",")
  end
  self:expect("Punctuator", ")")

  local body = self:parse_block()
  self:expect("Keyword", "end")
  return node("FunctionDeclaration", {
    identifier = identifier,
    scope = scope,
    parameters = parameters,
    body = body,
  })
end

-- Atomic and prefix expression portion of:
-- exp ::= nil | false | true | Number | String | '...' | function |
--         prefixexp | tableconstructor | exp binop exp | unop exp
-- function ::= function funcbody
-- prefixexp ::= var | functioncall | '(' exp ')'
function parser_methods:parse_primary()
  local token = self:peek()
  local token_type = token.type
  if token_type == "NilLiteral" then
    self:next()
    return node("NilLiteral", { raw = token.raw })
  elseif token_type == "BooleanLiteral" then
    self:next()
    return node("BooleanLiteral", { raw = token.raw, value = token.value })
  elseif token_type == "NumberLiteral" then
    self:next()
    return node("NumberLiteral", { raw = token.raw, value = token.value })
  elseif token_type == "StringLiteral" then
    self:next()
    return node("StringLiteral", { raw = token.raw, value = token.value })
  elseif token_type == "VarargLiteral" then
    self:next()
    return node("VarargLiteral", { raw = token.raw, line = token.line })
  elseif self:is_token("Punctuator", "{") then
    return self:parse_table()
  elseif self:consume("Keyword", "function") then
    return self:parse_function_body(nil, nil)
  else
    return self:parse_prefix_expression()
  end
end

-- used in parse_subexpression, put in module scope to avoid recreating
local binary_precedence = {
  ["or"] = 1,
  ["and"] = 2,

  ["<"] = 3,
  [">"] = 3,
  ["<="] = 3,
  [">="] = 3,
  ["~="] = 3,
  ["=="] = 3,

  ["|"] = 4,
  ["~"] = 5,
  ["&"] = 6,
  ["<<"] = 7,
  [">>"] = 7,

  [".."] = 8,

  ["+"] = 9,
  ["-"] = 9,

  ["*"] = 10,
  ["/"] = 10,
  ["//"] = 10,
  ["%"] = 10,
  -- precedence 11 is reserved for unary operators, below exponentiation "^"
  ["^"] = 12,
}
local right_associative = { ["^"] = true, [".."] = true }
local unary_operators = {
  ["-"] = true,
  ["#"] = true,
  ["not"] = true,
  ["~"] = true,
}

-- Precedence-aware implementation of:
-- exp ::= exp binop exp | unop exp
function parser_methods:parse_subexpression(minimum_precedence)
  local operator = self:peek().raw
  local left
  if unary_operators[operator] then
    self:next()
    -- Unary precedence is below exponentiation, so -2^2 parses as -(2^2).
    local argument = self:parse_subexpression(11)
    left = node("UnaryExpression", { operator = operator, argument = argument })
  else
    left = self:parse_primary()
  end

  while true do
    operator = self:peek().raw
    local precedence = binary_precedence[operator]
    -- stop combining if the next token is not a binary operator
    -- or its precedence is below the required minimum
    if precedence == nil or precedence < minimum_precedence then break end
    self:next()
    -- keep the same minimum for right-associative operators so an operator of
    -- equal precedence can be included in the right operand; increase it for
    -- left-associative operators to exclude equal precedence
    if not right_associative[operator] then precedence = precedence + 1 end
    local right = self:parse_subexpression(precedence)
    left = node(
      (operator == "and" or operator == "or") and "LogicalExpression"
        or "BinaryExpression",
      { operator = operator, left = left, right = right }
    )
  end
  return left
end

-- exp ::= nil | false | true | Number | String | '...' | function |
--         prefixexp | tableconstructor | exp binop exp | unop exp
function parser_methods:parse_expression() return self:parse_subexpression(1) end

-- end of expression parsing methods

local function is_assignable(expression)
  local expr_type = expression.type
  return expr_type == "Identifier"
    or expr_type == "MemberExpression"
    or expr_type == "IndexExpression"
end

-- attrib ::= '<' Name '>'
-- because attrib is always optional, return nil if next token is not '<'
function parser_methods:parse_attribute()
  if not self:is_token("Punctuator", "<") then return nil end
  local line = self:next().line
  local name = self:expect_identifier()
  self:expect("Punctuator", ">")
  return node("Attribute", { name = name.name, line = line })
end

-- declaratorlist ::= Name [attrib] {',' Name [attrib]}
function parser_methods:parse_declarator_list()
  local variables = {}
  local allow_attr = self.features.variable_attributes
  repeat
    local identifier = self:expect_identifier()
    local attribute
    if allow_attr then attribute = self:parse_attribute() end
    variables[#variables + 1] = node("VariableDeclarator", {
      identifier = identifier,
      attribute = attribute,
    })
  until not self:consume("Punctuator", ",")
  return variables
end

-- Lua 5.4: attnamelist ::= declaratorlist
-- Lua 5.5: attnamelist ::= [attrib] declaratorlist
function parser_methods:parse_declarators()
  local attribute
  if self.features.attribute_prefix then attribute = self:parse_attribute() end
  return attribute, self:parse_declarator_list()
end

function parser_methods:is_contextual_goto()
  if self:is_token("Identifier", "goto") and self.features.contextual_goto then
    local label = self:peek(2)
    return label.type == "Identifier" and label.raw ~= "goto"
  end
  return false
end

-- statement parsing methods

-- stat ::= ';'
--        | varlist '=' explist
--        | functioncall
--        | label
--        | break
--        | goto Name
--        | do block end
--        | while exp do block end
--        | repeat block until exp
--        | if exp then block {elseif exp then block} [else block] end
--        | for Name '=' exp ',' exp [',' exp] do block end
--        | for namelist in explist do block end
--        | function funcname funcbody
--        | local function Name funcbody
--        | global function Name funcbody
--        | local attnamelist ['=' explist]
--        | global attnamelist ['=' explist]
--        | global [attrib] '*'
-- label ::= '::' Name '::'
function parser_methods:parse_statement()
  if self.features.empty_statements and self:consume("Punctuator", ";") then
    return node("EmptyStatement")
  elseif self:is_token("Punctuator", "::") then
    local line = self:next().line
    local label = self:expect_identifier()
    self:expect("Punctuator", "::")
    return node("LabelStatement", { label = label, line = line })
  -- stat ::= goto Name
  elseif self:is_token("Keyword", "goto") or self:is_contextual_goto() then
    local line = self:next().line
    local label = self:expect_identifier()
    return node("GotoStatement", { label = label, line = line })
  -- do block end
  elseif self:consume("Keyword", "do") then
    local body = self:parse_block()
    self:expect("Keyword", "end")
    return node("DoStatement", { body = body })
  -- while exp do block end
  elseif self:consume("Keyword", "while") then
    local condition = self:parse_expression()
    self:expect("Keyword", "do")
    local body = self:parse_block()
    self:expect("Keyword", "end")
    return node("WhileStatement", { condition = condition, body = body })
  -- repeat block until exp
  elseif self:consume("Keyword", "repeat") then
    local body = self:parse_block()
    self:expect("Keyword", "until")
    local condition = self:parse_expression()
    return node("RepeatStatement", { body = body, condition = condition })
  elseif self:consume("Keyword", "if") then
    return self:parse_if()
  elseif self:consume("Keyword", "for") then
    return self:parse_for()
  -- function funcname funcbody
  elseif self:consume("Keyword", "function") then
    local identifier = self:parse_function_name()
    return self:parse_function_body(identifier, nil)
  elseif self:consume("Keyword", "local") then
    return self:parse_local()
  elseif self:consume("Keyword", "global") then
    return self:parse_global()
  elseif self:is_token("Keyword", "break") then
    local line = self:next().line
    return node("BreakStatement", { line = line })
  end
  return self:parse_assignment_or_call()
end

-- funcname ::= Name {'.' Name} [':' Name]
function parser_methods:parse_function_name()
  local expression = self:expect_identifier()
  while self:consume("Punctuator", ".") do
    local name = self:expect_identifier()
    expression = node(
      "MemberExpression",
      { base = expression, identifier = name, indexer = "." }
    )
  end
  if self:consume("Punctuator", ":") then
    local method = self:expect_identifier()
    expression = node(
      "MemberExpression",
      { base = expression, identifier = method, indexer = ":" }
    )
  end
  return expression
end

-- stat ::= if exp then block {elseif exp then block} [else block] end
function parser_methods:parse_if()
  local condition = self:parse_expression()
  self:expect("Keyword", "then")
  local body = self:parse_block()
  local clauses = { node("IfClause", { condition = condition, body = body }) }
  while self:consume("Keyword", "elseif") do
    condition = self:parse_expression()
    self:expect("Keyword", "then")
    body = self:parse_block()
    clauses[#clauses + 1] =
      node("ElseifClause", { condition = condition, body = body })
  end
  if self:consume("Keyword", "else") then
    body = self:parse_block()
    clauses[#clauses + 1] = node("ElseClause", { body = body })
  end
  self:expect("Keyword", "end")
  return node("IfStatement", { clauses = clauses })
end

-- invoke after the `for` is already consumed
function parser_methods:parse_for()
  local variable = self:expect_identifier()
  -- stat ::= for Name '=' exp ',' exp [',' exp] do block end
  if self:consume("Punctuator", "=") then
    local start = self:parse_expression()
    self:expect("Punctuator", ",")
    local limit = self:parse_expression()
    local step
    if self:consume("Punctuator", ",") then step = self:parse_expression() end
    self:expect("Keyword", "do")
    local body = self:parse_block()
    self:expect("Keyword", "end")
    return node("NumericForStatement", {
      variable = variable,
      start = start,
      limit = limit,
      step = step,
      body = body,
    })
  end

  -- stat ::= for namelist in explist do block end
  local variables = { variable }
  while self:consume("Punctuator", ",") do
    variables[#variables + 1] = self:expect_identifier()
  end
  self:expect("Keyword", "in")
  local iterators = self:parse_expression_list()
  self:expect("Keyword", "do")
  local body = self:parse_block()
  self:expect("Keyword", "end")
  return node("GenericForStatement", {
    variables = variables,
    iterators = iterators,
    body = body,
  })
end

-- stat ::= local function Name funcbody
--        | local attnamelist ['=' explist]
-- Invoked after the `local` is already consumed.
function parser_methods:parse_local()
  if self:consume("Keyword", "function") then
    local identifier = self:expect_identifier()
    return self:parse_function_body(identifier, "local")
  end

  local attribute, variables = self:parse_declarators()
  local init = {}
  if self:consume("Punctuator", "=") then
    init = self:parse_expression_list()
  end
  return node("VariableDeclaration", {
    scope = "local",
    attribute = attribute,
    variables = variables,
    init = init,
  })
end

-- stat ::= global function Name funcbody
--        | global attnamelist ['=' explist]
--        | global [attrib] '*'
-- Invoked after the `global` is already consumed.
function parser_methods:parse_global()
  if self:consume("Keyword", "function") then
    local identifier = self:expect_identifier()
    return self:parse_function_body(identifier, "global")
  end

  local attribute = self:parse_attribute()
  if self:consume("Punctuator", "*") then
    return node("GlobalWildcardDeclaration", { attribute = attribute })
  end

  local variables = self:parse_declarator_list()
  local init = self:consume("Punctuator", "=") and self:parse_expression_list()
    or {}
  return node("VariableDeclaration", {
    scope = "global",
    attribute = attribute,
    variables = variables,
    init = init,
  })
end

-- stat ::= varlist '=' explist | functioncall
-- varlist ::= var {',' var}
function parser_methods:parse_assignment_or_call()
  local expression = self:parse_prefix_expression()
  -- return early here because functioncall is never assignable,
  -- if there is a ',' or '=' later, it will be caught in caller
  if expression.type == "CallExpression" then
    return node("FunctionCallStatement", { expression = expression })
  end

  local variables = {}
  while true do
    if not is_assignable(expression) then
      syntax_error(self:peek(), "invalid assignment target")
    end
    variables[#variables + 1] = expression
    if not self:consume("Punctuator", ",") then break end
    expression = self:parse_prefix_expression()
  end
  self:expect("Punctuator", "=")
  local init = self:parse_expression_list()
  return node("AssignmentStatement", { variables = variables, init = init })
end

-- Lua 5.1: block ::= {stat [';']} [laststat [';']]
--          laststat ::= return [explist] | break
-- Lua 5.2+: block ::= {stat} [retstat]
--           retstat ::= return [explist] [';']
function parser_methods:parse_block()
  local body = {}
  local final_statement = false
  local allow_empty = self.features.empty_statements
  local break_must_be_last = self.features.break_must_be_last
  while true do
    local token = self:peek()
    if is_block_follow(token) then break end
    if final_statement then
      syntax_error(token, "statement must be last in its block")
    end

    if self:consume("Keyword", "return") then
      local empty_return = is_block_follow(self:peek())
        or self:is_token("Punctuator", ";")
      local arguments = empty_return and {} or self:parse_expression_list()
      body[#body + 1] = node("ReturnStatement", { arguments = arguments })
      final_statement = true
      self:consume("Punctuator", ";")
    else
      local statement = self:parse_statement()
      body[#body + 1] = statement
      -- Lua 5.1 treats both return and break as final statements. Later
      -- profiles keep return final but allow break among ordinary statements.
      if break_must_be_last and statement.type == "BreakStatement" then
        final_statement = true
      end
      if not allow_empty then self:consume("Punctuator", ";") end
    end
  end
  return body
end

-- end of statement parsing methods

local feature_profiles = {
  ["5.1"] = {
    break_must_be_last = true,
    reject_newline_before_call_parenthesis = true,
  },
  ["LuaJIT"] = {
    contextual_goto = true,
    break_must_be_last = true,
    reject_newline_before_call_parenthesis = true,
  },
  ["5.2"] = {
    empty_statements = true,
  },
  ["5.3"] = {
    empty_statements = true,
  },
  ["5.4"] = {
    empty_statements = true,
    variable_attributes = true,
  },
  ["5.5"] = {
    empty_statements = true,
    variable_attributes = true,
    attribute_prefix = true,
    named_varargs = true,
  },
}

local function new_parser(source, options)
  options = options or {}
  local lua_version = options.lua_version or "5.1"
  local features = feature_profiles[lua_version]
  if features == nil then
    error(format("unsupported Lua version '%s'", tostring(lua_version)), 3)
  end
  return setmetatable({
    source = source,
    scanner = lexer.from_string(source, { lua_version = lua_version }),
    features = features,
    tokens = {},
    comments = {},
    pending_comments = {},
    lookahead = {},
  }, parser_mt)
end

--- Parse `source` using `options.lua_version`, which defaults to `"5.1"`.
--- Returns `{ ast = chunk, tokens = tokens }` and raises on lexical or syntax
--- errors. For n source bytes, parsing takes O(n) time and O(n) space; the
--- recursive parser uses O(h) stack space for syntactic nesting depth h.
local function parse(source, options)
  if type(source) ~= "string" then error("source must be a string", 2) end
  local state = new_parser(source, options)
  local body = state:parse_block()
  state:expect("EOF")
  local ast = node("Chunk", { body = body, comments = state.comments })
  return { ast = ast, tokens = state.tokens }
end

-- Public map from AST node type to all fields that type can contain across the
-- supported profiles. Callers should treat this exported table as read-only.
-- Fields whose values are nil are absent from actual nodes. Only nodes used as
-- semantic diagnostic anchors currently have a line field.
local node_fields = {
  ["Chunk"] = { "body", "comments" },
  ["BreakStatement"] = { "line" },
  ["ReturnStatement"] = { "arguments" },
  ["IfStatement"] = { "clauses" },
  ["WhileStatement"] = { "condition", "body" },
  ["DoStatement"] = { "body" },
  ["RepeatStatement"] = { "body", "condition" },
  ["VariableDeclaration"] = { "scope", "attribute", "variables", "init" },
  ["GlobalWildcardDeclaration"] = { "attribute" },
  ["AssignmentStatement"] = { "variables", "init" },
  ["FunctionCallStatement"] = { "expression" },
  ["FunctionDeclaration"] = { "identifier", "scope", "parameters", "body" },
  ["NumericForStatement"] = { "variable", "start", "limit", "step", "body" },
  ["GenericForStatement"] = { "variables", "iterators", "body" },
  ["GotoStatement"] = { "label", "line" },
  ["LabelStatement"] = { "label", "line" },
  ["EmptyStatement"] = {},
  ["IfClause"] = { "condition", "body" },
  ["ElseifClause"] = { "condition", "body" },
  ["ElseClause"] = { "body" },
  ["VariableDeclarator"] = { "identifier", "attribute" },
  ["Attribute"] = { "name", "line" },
  ["VarargParameter"] = { "identifier", "line" },
  ["NilLiteral"] = { "raw" },
  ["BooleanLiteral"] = { "raw", "value" },
  ["NumberLiteral"] = { "raw", "value" },
  ["StringLiteral"] = { "raw", "value" },
  ["VarargLiteral"] = { "raw", "line" },
  ["Identifier"] = { "name", "line" },
  ["TableConstructorExpression"] = { "fields" },
  ["BinaryExpression"] = { "operator", "left", "right" },
  ["LogicalExpression"] = { "operator", "left", "right" },
  ["UnaryExpression"] = { "operator", "argument" },
  ["ParenthesizedExpression"] = { "expression" },
  ["MemberExpression"] = { "base", "identifier", "indexer" },
  ["IndexExpression"] = { "base", "index" },
  ["CallExpression"] = { "base", "arguments" },
  ["TableKey"] = { "key", "value" },
  ["TableKeyString"] = { "key", "value" },
  ["TableValue"] = { "value" },
  ["Comment"] = { "raw", "multiline", "previous_token", "next_token" },
}

return {
  node_fields = node_fields,
  parse = parse,
}
end

loaders["luaparse.semantic"] = function(...)
local error = error
local format = string.format
local ipairs = ipairs
local setmetatable = setmetatable
local type = type
local append = table.insert
local pop = table.remove

-- some features (for example `break statement must be in a loop`)
-- are enabled for every version, thus no need to specify them here
local feature_profiles = {
  ["5.1"] = {},
  ["LuaJIT"] = { gotos = true },
  ["5.2"] = { gotos = true, environment = true },
  ["5.3"] = { gotos = true, environment = true },
  ["5.4"] = {
    gotos = true,
    environment = true,
    attributes = true,
    forbid_visible_label_shadowing = true,
  },
  ["5.5"] = {
    gotos = true,
    environment = true,
    attributes = true,
    forbid_visible_label_shadowing = true,
    global_declarations = true,
    readonly_loop_variables = true,
    named_varargs = true,
  },
}

local checker_methods = {}
local checker_mt = { __index = checker_methods, __metatable = false }

function checker_methods:adjust_loop_depth(delta)
  self.current_function.loop_depth = self.current_function.loop_depth + delta
end

local function statement_has_body(statement_type)
  return statement_type == "DoStatement"
    or statement_type == "WhileStatement"
    or statement_type == "RepeatStatement"
    or statement_type == "NumericForStatement"
    or statement_type == "GenericForStatement"
end

-- returns nil if this goto does not jump into the scope of a declaration
-- otherwise a declaration string that the goto jump into its scope
local function jump_into_declaration(node, goto_index, label_index)
  if label_index < goto_index then return nil end
  local body = node.body

  local decl = ""
  for i = goto_index + 1, label_index do
    local statement = body[i]
    local stat_type = statement.type
    if stat_type == "VariableDeclaration" and #statement.variables > 0 then
      decl = statement.variables[1].identifier.name
    elseif stat_type == "FunctionDeclaration" and statement.scope ~= nil then
      decl = statement.identifier.name
    elseif stat_type == "GlobalWildcardDeclaration" then
      decl = "*"
    end
    if decl ~= "" then break end
  end
  if decl == "" then return nil end
  if node.type == "RepeatStatement" then return decl end

  for i = label_index, #body do
    local stat_type = body[i].type
    if stat_type ~= "LabelStatement" and stat_type ~= "EmptyStatement" then
      return decl
    end
  end
  return nil
end

-- Validate goto and label statements within one function.
-- A goto must resolve to the nearest visible label in its block or an
-- outer block. Labels are visible throughout their block, including
-- before declaration and inner blocks, but never across function boundaries.
--
-- A goto cannot enter the scope of a variable declaration. In Lua 5.2-5.4
-- and LuaJIT this restriction applies to local variables; in Lua 5.5 it
-- also applies to global declarations. A variable's scope ends at the last
-- non-void statement of its block, so trailing labels are outside its scope.
-- The exception is a repeat body: its declarations remain in scope through
-- the until condition, so trailing labels are still inside their scope.
--
-- Two labels with the same name cannot be declared in the same block.
-- Lua 5.2, Lua 5.3, and LuaJIT allow a nested label to shadow an enclosing
-- label. Lua 5.4 and Lua 5.5 reject a label when a previously declared label
-- with the same name is visible at the point of declaration.
function checker_methods:validate_goto_and_label(func)
  if not self.features.gotos then return end

  local forbid_visible_label_shadowing =
    self.features.forbid_visible_label_shadowing
  local node2parent = {}
  -- node to dict of (label_name to index in the node body)
  local node2labels = {}

  local function find_label(name, node)
    while node ~= nil do
      local index = node2labels[node][name]
      if index then return node, index end
      node = node2parent[node]
    end
    return nil, 0
  end

  -- note, label's visibility never extends across function boundaries,
  -- so nested functions are ignored in DFS and checked separately

  -- collect all node2labels and node2parent items via DFS
  local function collect_labels(has_body, parent)
    if parent then node2parent[has_body] = parent end
    -- from label name (string) to index in the node body (int)
    local label2index = {}
    node2labels[has_body] = label2index
    for i, statement in ipairs(has_body.body) do
      local stat_type = statement.type
      if stat_type == "LabelStatement" then
        local name = statement.label.name
        local index = label2index[name]
        local node_defined_name = index and has_body or nil
        if node_defined_name == nil and forbid_visible_label_shadowing then
          node_defined_name, index = find_label(name, parent)
        end
        if node_defined_name ~= nil then
          self:add_control_error(
            statement,
            'label "%s" on line %d already defined on line %d',
            name,
            statement.line,
            node_defined_name.body[index].line
          )
        else
          label2index[name] = i
        end
      elseif statement_has_body(stat_type) then
        collect_labels(statement, has_body)
      elseif stat_type == "IfStatement" then
        for _, clause in ipairs(statement.clauses) do
          collect_labels(clause, has_body)
        end
      end
    end
  end

  -- DFS to resolve goto statement in a `has_body`,
  -- stack_index records the index of each `has_body` in the stack
  local function resolve_gotos(has_body, stack_index)
    for i, statement in ipairs(has_body.body) do
      local stat_type = statement.type
      stack_index[has_body] = i
      if stat_type == "GotoStatement" then
        local name = statement.label.name
        local node, index = find_label(name, has_body)
        if node == nil then
          self:add_control_error(
            statement,
            "no visible label '%s' for <goto> at line %d",
            name,
            statement.line
          )
        else
          local decl = jump_into_declaration(node, stack_index[node], index)
          if decl then
            self:add_control_error(
              statement,
              "<goto %s> at line %d jumps into the scope of '%s'",
              name,
              statement.line,
              decl
            )
          end
        end
      elseif statement_has_body(stat_type) then
        resolve_gotos(statement, stack_index)
      elseif stat_type == "IfStatement" then
        for _, clause in ipairs(statement.clauses) do
          resolve_gotos(clause, stack_index)
        end
      end
    end
    stack_index[has_body] = nil
  end

  collect_labels(func)
  resolve_gotos(func, {})
end

-- Goto and label validation runs before the normal AST traversal. Defer its
-- errors by node so they are emitted in source order with other diagnostics.
function checker_methods:add_control_error(node, ...)
  local errors = self.control_errors[node]
  if errors == nil then
    errors = {}
    self.control_errors[node] = errors
  end
  append(errors, format(...))
end

function checker_methods:emit_control_errors(node)
  local errors = self.control_errors[node]
  if errors == nil then return end
  for i = 1, #errors do
    self:add_diagnostic(node, errors[i])
  end
end

function checker_methods:add_diagnostic(node, ...)
  append(self.diagnostics, { message = format(...), line = node.line })
end

function checker_methods:push_scope()
  append(self.scopes, { bindings = {}, global_declaration = false })
end

function checker_methods:pop_scope() pop(self.scopes) end

function checker_methods:declare(name, readonly)
  local scope = self.scopes[#self.scopes]
  scope.bindings[name] = { name = name, readonly = readonly or false }
end

function checker_methods:declare_global(name, readonly)
  local scope = self.scopes[#self.scopes]
  scope.global_declaration = true
  self:declare(name, readonly)
end

function checker_methods:declare_wildcard(readonly)
  local scope = self.scopes[#self.scopes]
  scope.global_declaration = true
  scope.wildcard = { readonly = readonly or false }
end

function checker_methods:resolve(name)
  -- Explicit declarations always take precedence over wildcard declarations,
  -- including an explicit declaration in an enclosing scope.
  for index = #self.scopes, 1, -1 do
    local binding = self.scopes[index].bindings[name]
    if binding ~= nil then return binding end
  end

  if self.features.global_declarations then
    for index = #self.scopes, 1, -1 do
      local wildcard = self.scopes[index].wildcard
      if wildcard ~= nil then return wildcard end
    end
    for index = #self.scopes, 1, -1 do
      if self.scopes[index].global_declaration then return nil end
    end
  end

  return { readonly = false }
end

function checker_methods:visit_identifier(identifier, assignment)
  local binding = self:resolve(identifier.name)
  if binding == nil then
    self:add_diagnostic(
      identifier,
      "variable '%s' not declared",
      identifier.name
    )
  elseif assignment and binding.readonly then
    self:add_diagnostic(
      identifier,
      "attempt to assign to const variable '%s'",
      identifier.name
    )
  end
end

function checker_methods:validate_attribute(attribute, is_global)
  if attribute == nil or not self.features.attributes then return nil end
  local name = attribute.name
  if name ~= "const" and name ~= "close" then
    self:add_diagnostic(attribute, "unknown attribute '%s'", name)
    return nil
  end
  if is_global and name == "close" then
    self:add_diagnostic(attribute, "global variables cannot be to-be-closed")
  end
  return name
end

function checker_methods:visit_variable_declaration(statement)
  local is_global = statement.scope == "global"
  local prefix = self:validate_attribute(statement.attribute, is_global)
  local effective = {}
  local close_count = 0

  for index, variable in ipairs(statement.variables) do
    local postfix = self:validate_attribute(variable.attribute, is_global)
    local attribute
    if variable.attribute ~= nil then
      attribute = postfix
    else
      attribute = prefix
    end
    effective[index] = attribute
    if attribute == "close" then
      close_count = close_count + 1
      if close_count > 1 then
        self:add_diagnostic(
          variable.attribute or variable.identifier,
          "multiple to-be-closed variables in local list"
        )
      end
    end
  end

  self:visit_expression_list(statement.init)

  for index, variable in ipairs(statement.variables) do
    local readonly = effective[index] == "const" or effective[index] == "close"
    if is_global and self.features.global_declarations then
      self:declare_global(variable.identifier.name, readonly)
    else
      self:declare(variable.identifier.name, readonly)
    end
  end
end

function checker_methods:visit_global_wildcard(statement)
  local attribute = self:validate_attribute(statement.attribute, true)
  self:declare_wildcard(attribute == "const" or attribute == "close")
end

function checker_methods:visit_assignment_target(expression)
  local expression_type = expression.type
  if expression_type == "Identifier" then
    self:visit_identifier(expression, true)
  elseif expression_type == "MemberExpression" then
    self:visit_expression(expression.base)
  elseif expression_type == "IndexExpression" then
    self:visit_expression(expression.base)
    self:visit_expression(expression.index)
  end
end

function checker_methods:visit_function(function_node)
  local previous_function = self.current_function
  local parameters = function_node.parameters
  local variadic = #parameters > 0
    and parameters[#parameters].type == "VarargParameter"
  self.current_function = { loop_depth = 0, variadic = variadic }

  self:validate_goto_and_label(function_node)
  self:push_scope()

  if
    function_node.identifier ~= nil
    and function_node.identifier.type == "MemberExpression"
    and function_node.identifier.indexer == ":"
  then
    self:declare("self", false)
  end

  for _, parameter in ipairs(function_node.parameters) do
    if parameter.type == "Identifier" then
      self:declare(parameter.name, false)
    elseif parameter.identifier ~= nil then
      self:declare(parameter.identifier.name, self.features.named_varargs)
    end
  end

  self:visit_block(function_node.body)
  self:pop_scope()
  self.current_function = previous_function
end

function checker_methods:visit_expression_list(expressions)
  for i = 1, #expressions do
    self:visit_expression(expressions[i])
  end
end

function checker_methods:visit_expression(expression)
  local expr_type = expression.type
  if expr_type == "Identifier" then
    self:visit_identifier(expression, false)
  elseif expr_type == "VarargLiteral" then
    if not self.current_function.variadic then
      self:add_diagnostic(
        expression,
        "cannot use '...' outside a vararg function near '...'"
      )
    end
  elseif
    expr_type == "BinaryExpression" or expr_type == "LogicalExpression"
  then
    self:visit_expression(expression.left)
    self:visit_expression(expression.right)
  elseif expr_type == "UnaryExpression" then
    self:visit_expression(expression.argument)
  elseif expr_type == "ParenthesizedExpression" then
    self:visit_expression(expression.expression)
  elseif expr_type == "MemberExpression" then
    self:visit_expression(expression.base)
  elseif expr_type == "IndexExpression" then
    self:visit_expression(expression.base)
    self:visit_expression(expression.index)
  elseif expr_type == "CallExpression" then
    self:visit_expression(expression.base)
    self:visit_expression_list(expression.arguments)
  elseif expr_type == "TableConstructorExpression" then
    for _, field in ipairs(expression.fields) do
      if field.type == "TableKey" then self:visit_expression(field.key) end
      self:visit_expression(field.value)
    end
  elseif expr_type == "FunctionDeclaration" then
    self:visit_function(expression)
  end
end

function checker_methods:visit_block_contents(body)
  for i = 1, #body do
    self:visit_statement(body[i])
  end
end

function checker_methods:visit_block(body)
  self:push_scope()
  self:visit_block_contents(body)
  self:pop_scope()
end

function checker_methods:visit_statement(statement)
  local stat_type = statement.type
  if stat_type == "BreakStatement" then
    if self.current_function.loop_depth == 0 then
      self:add_diagnostic(statement, "break outside loop near 'break'")
    end
  elseif stat_type == "GotoStatement" or stat_type == "LabelStatement" then
    self:emit_control_errors(statement)
  elseif stat_type == "ReturnStatement" then
    self:visit_expression_list(statement.arguments)
  elseif stat_type == "DoStatement" then
    self:visit_block(statement.body)
  elseif stat_type == "WhileStatement" then
    self:visit_expression(statement.condition)
    self:adjust_loop_depth(1)
    self:visit_block(statement.body)
    self:adjust_loop_depth(-1)
  elseif stat_type == "RepeatStatement" then
    self:adjust_loop_depth(1)
    self:push_scope()
    self:visit_block_contents(statement.body)
    self:visit_expression(statement.condition)
    self:pop_scope()
    self:adjust_loop_depth(-1)
  elseif stat_type == "IfStatement" then
    for _, clause in ipairs(statement.clauses) do
      if clause.condition ~= nil then
        self:visit_expression(clause.condition)
      end
      self:visit_block(clause.body)
    end
  elseif stat_type == "NumericForStatement" then
    self:visit_expression(statement.start)
    self:visit_expression(statement.limit)
    if statement.step ~= nil then self:visit_expression(statement.step) end
    self:push_scope()
    self:declare(statement.variable.name, self.features.readonly_loop_variables)
    self:adjust_loop_depth(1)
    self:visit_block(statement.body)
    self:adjust_loop_depth(-1)
    self:pop_scope()
  elseif stat_type == "GenericForStatement" then
    self:visit_expression_list(statement.iterators)
    self:push_scope()
    local readonly_loop_variables = self.features.readonly_loop_variables
    for index, variable in ipairs(statement.variables) do
      self:declare(variable.name, readonly_loop_variables and index == 1)
    end
    self:adjust_loop_depth(1)
    self:visit_block(statement.body)
    self:adjust_loop_depth(-1)
    self:pop_scope()
  elseif stat_type == "VariableDeclaration" then
    self:visit_variable_declaration(statement)
  elseif stat_type == "GlobalWildcardDeclaration" then
    self:visit_global_wildcard(statement)
  elseif stat_type == "AssignmentStatement" then
    for _, variable in ipairs(statement.variables) do
      self:visit_assignment_target(variable)
    end
    self:visit_expression_list(statement.init)
  elseif stat_type == "FunctionCallStatement" then
    self:visit_expression(statement.expression)
  elseif stat_type == "FunctionDeclaration" then
    if statement.scope == "local" then
      self:declare(statement.identifier.name, false)
    elseif
      statement.scope == "global" and self.features.global_declarations
    then
      self:declare_global(statement.identifier.name, false)
    else
      self:visit_assignment_target(statement.identifier)
    end
    self:visit_function(statement)
  end
end

--- Check a parser-produced Chunk without mutating it.
--- `options.lua_version` defaults to `"5.1"`. Returns source-ordered
--- `{ message, line }` diagnostics and raises only for invalid arguments.
--- For n AST nodes and maximum scope depth d, ordinary checking takes O(n*d)
--- time because identifier lookup walks active scopes. Goto/label checking and
--- the complete pass are O(n^2) in the worst case. Space usage is O(n), with
--- O(h) recursive stack space for AST nesting depth h.
local function check(ast, options)
  if type(ast) ~= "table" or ast.type ~= "Chunk" then
    error("ast must be a Chunk node", 2)
  end
  options = options or {}
  local lua_version = options.lua_version or "5.1"
  local features = feature_profiles[lua_version]
  if features == nil then
    error("unsupported Lua version " .. lua_version, 2)
  end

  local checker = setmetatable({
    control_errors = {},
    diagnostics = {},
    features = features,
    scopes = {},
  }, checker_mt)

  checker:push_scope()
  if features.environment then checker:declare("_ENV", false) end
  checker.current_function = { loop_depth = 0, variadic = true }
  checker:validate_goto_and_label(ast)
  checker:visit_block(ast.body)
  checker:pop_scope()
  return checker.diagnostics
end

return { check = check }
end

---------------------------------------------------------------------------------------------------
-- The application
---------------------------------------------------------------------------------------------------

local parser = require("luaparse.parser")
local semantic = require("luaparse.semantic")

local files = tonumber(arg and arg[1]) or 110

local seed = 65537
local function rand(k)
  seed = seed * 16807 % 2147483647
  return seed % k + 1
end

-- The project: every file is put together from pieces of ordinary code with names of its own.
local pieces = {
  [==[
-- a stack of $a
local $A = {}
$A.__index = $A

function $A.new(limit)
  return setmetatable({ items = {}, size = 0, limit = limit or $n }, $A)
end

function $A:push(value)
  if self.size >= self.limit then
    return nil, "full: " .. self.limit
  end
  self.size = self.size + 1
  self.items[self.size] = value
  return true
end

function $A:pop()
  local value = self.items[self.size]
  self.items[self.size] = nil; self.size = self.size - 1
  return value
end
]==],
  [==[
local function $a($b, $c, ...)
  local $d, extra = 0, select("#", ...)
  for i = 1, #$b do
    if $b[i] % $n == 0 and not $c or $b[i] > -$n ^ 2 then
      $d = $d + $b[i] * ($c or 1) - i / $n
    elseif $b[i] == $n then
      break
    end
  end
  return $d
end
]==],
  [==[
--[[ reads the $a file:
     one $b for each line ]]
function read_$a(name)
  local handle = assert(io.open(name, 'rb'))
  local $b, line_number = {}, 0
  for line in handle:lines() do
    line_number = line_number + 1
    local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if key then
      $b[key] = tonumber(value) or value
    elseif line:find '%S' then
      error(("%s:%d: syntax"):format(name, line_number), 0)
    end
  end
  handle:close()
  return $b
end
]==],
  [==[
local $a = {
  name = "$b \"quoted\" \65\t", [1] = 0x1F, 3.5e2; [[long
text]], $c = { $n, $n, $n; n = 3 },
  ["key " .. $n] = function(x) return x and -x or nil end,
}
repeat
  local $d = table.remove($a)
  $a[#$a + 1] = $d
until $d == nil or #$a > $n
while $a.$c do $a = $a.$c end
]==],
  [==[
do
  local $a, $b = 1, { }
  local function visit(node, depth)
    if type(node) ~= "table" then return depth end
    for key, child in pairs(node) do
      $b[key] = visit(child, depth + 1)
    end
    return depth - $a
  end
  visit($b, $n); ($b.last or print)("done", ... == nil)
end
]==],
}

local words = { "stack", "total", "entry", "buffer", "margin", "route", "cursor", "weight", "parent", "limit", "token" }

local function write_source(count)
  local out = {}
  out[1] = "-- generated for the test\nlocal print, pairs = print, pairs\n"
  for i = 1, count do
    local names = { n = tostring(rand(500)) }
    for _, letter in ipairs { "a", "b", "c", "d" } do
      names[letter] = words[rand(#words)] .. "_" .. letter .. i
    end
    names.A = names.a:gsub("^%l", string.upper)
    out[#out + 1] = pieces[rand(#pieces)]:gsub("%$(%a)", names)
  end
  return table.concat(out, "\n")
end

---------------------------------------------------------------------------------------------------
-- The formatter: a table of functions, one for each kind of node

local Printer = {}
Printer.__index = Printer

function Printer.new()
  return setmetatable({ lines = {}, level = 0 }, Printer)
end

function Printer:line(text)
  self.lines[#self.lines + 1] = ("  "):rep(self.level) .. text
end

function Printer:block(statements)
  self.level = self.level + 1
  for _, statement in ipairs(statements) do
    self[statement.type](self, statement)
  end
  self.level = self.level - 1
end

function Printer:list(nodes)
  local out = {}
  for i, node in ipairs(nodes) do out[i] = self[node.type](self, node) end
  return table.concat(out, ", ")
end

function Printer:expr(node) return self[node.type](self, node) end

-- The text of a function needs lines of its own: print it with a second printer.
function Printer:function_text(node, head)
  local inner = Printer.new()
  inner.level = self.level
  inner:block(node.body)
  local body = #inner.lines > 0 and table.concat(inner.lines, "\n") .. "\n" or ""
  return head .. "(" .. self:list(node.parameters) .. ")\n" .. body .. ("  "):rep(self.level) .. "end"
end

function Printer:Identifier(node) return node.name end
function Printer:VarargParameter() return "..." end
function Printer:NilLiteral() return "nil" end
function Printer:BooleanLiteral(node) return node.raw end
function Printer:NumberLiteral(node) return node.raw end
function Printer:StringLiteral(node) return node.raw end
function Printer:VarargLiteral() return "..." end
function Printer:ParenthesizedExpression(node) return "(" .. self:expr(node.expression) .. ")" end
function Printer:MemberExpression(node) return self:expr(node.base) .. node.indexer .. node.identifier.name end
function Printer:IndexExpression(node) return self:expr(node.base) .. "[" .. self:expr(node.index) .. "]" end
function Printer:CallExpression(node) return self:expr(node.base) .. "(" .. self:list(node.arguments) .. ")" end
function Printer:UnaryExpression(node)
  local argument = self:expr(node.argument)
  local apart = node.operator == "not" or argument:sub(1, 1) == "-" -- "--" would begin a comment
  return node.operator .. (apart and " " or "") .. argument
end
function Printer:BinaryExpression(node)
  return self:expr(node.left) .. " " .. node.operator .. " " .. self:expr(node.right)
end
Printer.LogicalExpression = Printer.BinaryExpression
function Printer:TableKey(node) return "[" .. self:expr(node.key) .. "] = " .. self:expr(node.value) end
function Printer:TableKeyString(node) return node.key.name .. " = " .. self:expr(node.value) end
function Printer:TableValue(node) return self:expr(node.value) end
function Printer:TableConstructorExpression(node)
  return #node.fields == 0 and "{}" or "{ " .. self:list(node.fields) .. " }"
end

function Printer:FunctionDeclaration(node)
  if not node.identifier then return self:function_text(node, "function") end
  local head = (node.scope and node.scope .. " " or "") .. "function " .. self:expr(node.identifier)
  self:line(self:function_text(node, head))
end
function Printer:VariableDeclaration(node)
  local names = {}
  for i, variable in ipairs(node.variables) do names[i] = variable.identifier.name end
  self:line("local " .. table.concat(names, ", ") .. (#node.init > 0 and " = " .. self:list(node.init) or ""))
end
function Printer:AssignmentStatement(node) self:line(self:list(node.variables) .. " = " .. self:list(node.init)) end
function Printer:FunctionCallStatement(node)
  local text = self:expr(node.expression)
  self:line(text:sub(1, 1) == "(" and ";" .. text or text)
end
function Printer:ReturnStatement(node) self:line("return" .. (#node.arguments > 0 and " " or "") .. self:list(node.arguments)) end
function Printer:BreakStatement() self:line("break") end
function Printer:EmptyStatement() end
function Printer:DoStatement(node)
  self:line("do")
  self:block(node.body)
  self:line("end")
end
function Printer:WhileStatement(node)
  self:line("while " .. self:expr(node.condition) .. " do")
  self:block(node.body)
  self:line("end")
end
function Printer:RepeatStatement(node)
  self:line("repeat")
  self:block(node.body)
  self:line("until " .. self:expr(node.condition))
end
function Printer:NumericForStatement(node)
  local range = { node.start, node.limit, node.step }
  self:line("for " .. node.variable.name .. " = " .. self:list(range) .. " do")
  self:block(node.body)
  self:line("end")
end
function Printer:GenericForStatement(node)
  self:line("for " .. self:list(node.variables) .. " in " .. self:list(node.iterators) .. " do")
  self:block(node.body)
  self:line("end")
end
function Printer:IfStatement(node)
  for i, clause in ipairs(node.clauses) do
    if clause.condition then
      self:line((i == 1 and "if " or "elseif ") .. self:expr(clause.condition) .. " then")
    else
      self:line("else")
    end
    self:block(clause.body)
  end
  self:line("end")
end

---------------------------------------------------------------------------------------------------
-- The linter: walks any tree by the list of fields that the library publishes

local function walk(node, visit, depth)
  if node.type then visit(node, depth) end
  local fields = node.type and parser.node_fields[node.type]
  if fields then
    for _, field in ipairs(fields) do
      if type(node[field]) == "table" then walk(node[field], visit, depth + 1) end
    end
  else
    for _, child in ipairs(node) do walk(child, visit, depth) end
  end
end

local function lint(ast)
  local declared, uses = {}, {}
  local result = { nodes = 0, functions = 0, deepest = 0, unused = {} }
  walk(ast, function(node, depth)
    result.nodes = result.nodes + 1
    result.deepest = math.max(result.deepest, depth)
    if node.type == "FunctionDeclaration" then
      result.functions = result.functions + 1
    elseif node.type == "VariableDeclaration" then
      for _, variable in ipairs(node.variables) do
        declared[#declared + 1] = variable.identifier
      end
    elseif node.type == "Identifier" then
      uses[node.name] = (uses[node.name] or 0) + 1
    end
  end, 0)
  for _, identifier in ipairs(declared) do
    if uses[identifier.name] == 1 then
      result.unused[#result.unused + 1] = identifier.name .. " in line " .. identifier.line
    end
  end
  return result
end

local function same_tree(a, b)
  if a.type ~= b.type then return false end
  if not a.type then
    if #a ~= #b then return false end
    for i = 1, #a do
      if not same_tree(a[i], b[i]) then return false end
    end
    return true
  end
  for _, field in ipairs(parser.node_fields[a.type]) do
    if field ~= "line" and field ~= "comments" then
      local x, y = a[field], b[field]
      if type(x) == "table" and type(y) == "table" then
        if not same_tree(x, y) then return false end
      elseif x ~= y then
        return false
      end
    end
  end
  return true
end

local total = { bytes = 0, tokens = 0, nodes = 0, functions = 0, unused = 0, comments = 0, formatted = 0, deepest = 0 }
local checksum, example = 0, nil

for i = 1, files do
  local source = write_source(8)
  local parsed = parser.parse(source, { lua_version = "5.1" })
  local found = lint(parsed.ast)
  local mistakes = semantic.check(parsed.ast, { lua_version = "5.1" })
  if #mistakes > 0 then error("file " .. i .. ": " .. mistakes[1].message) end

  local printer = Printer.new()
  printer.level = -1
  printer:block(parsed.ast.body)
  local formatted = table.concat(printer.lines, "\n") .. "\n"
  local again = parser.parse(formatted, { lua_version = "5.1" })
  if not same_tree(parsed.ast, again.ast) then error("formatting changed file " .. i) end

  for j = 1, #formatted, 3 do
    checksum = (checksum * 31 + formatted:byte(j)) % 16777213
  end
  total.bytes = total.bytes + #source
  total.tokens = total.tokens + #parsed.tokens
  total.nodes = total.nodes + found.nodes
  total.functions = total.functions + found.functions
  total.unused = total.unused + #found.unused
  total.comments = total.comments + #parsed.ast.comments
  total.formatted = total.formatted + #formatted
  total.deepest = math.max(total.deepest, found.deepest)
  example = example or found.unused[1]
end

-- Mistakes that the checker and the parser have to find
local bad = semantic.check(parser.parse("for i = 1, 3 do local x <const> = i; x = 2 end break", { lua_version = "5.4" }).ast,
  { lua_version = "5.4" })
if #bad ~= 2 then error("expected two mistakes, found " .. #bad) end
local refused = 0
for _, text in ipairs { "x = = 1", "if x then", "local 1", "f(", "s = 'open", "return 1 x = 2" } do
  if not pcall(parser.parse, text) then refused = refused + 1 end
end
if refused ~= 6 then error("wrong code was accepted") end

print(string.format("%d files, %d bytes, %d tokens, %d comments", files, total.bytes, total.tokens, total.comments))
print(string.format("%d nodes, depth %d, %d functions, %d unused locals, first: %s", total.nodes, total.deepest,
  total.functions, total.unused, example or "none"))
print(string.format("formatted %d bytes, checksum %d; %s", total.formatted, checksum, bad[1].message))
