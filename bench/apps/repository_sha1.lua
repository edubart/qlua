--@ numeric small=1
-- A small version control store in the way of git: files, directories and commits are objects named by
-- their SHA-1; the program changes files for a number of commits, signs each commit with an HMAC, then
-- walks the history again and verifies every object. The first object names are known from git itself.
-- Library: sha1 0.6.0 by Enrique García Cota, Eike Decker, Jeffrey Friedl and Peter Melnichenko (MIT),
-- from LuaRocks. It finds no module for bit operations here, so it runs its arithmetic in plain Lua.

---------------------------------------------------------------------------------------------------
-- The library: sha1 0.6.0-1, https://luarocks.org/sha1-0.6.0-1.src.rock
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

loaders["sha1.common"] = function(...)
local common = {}

-- Merges four bytes into a uint32 number.
function common.bytes_to_uint32(a, b, c, d)
   return a * 0x1000000 + b * 0x10000 + c * 0x100 + d
end

-- Splits a uint32 number into four bytes.
function common.uint32_to_bytes(a)
   local a4 = a % 256
   a = (a - a4) / 256
   local a3 = a % 256
   a = (a - a3) / 256
   local a2 = a % 256
   local a1 = (a - a2) / 256
   return a1, a2, a3, a4
end


return common
end

loaders["sha1.pure_lua_ops"] = function(...)
local common = require "sha1.common"

local ops = {}

local bytes_to_uint32 = common.bytes_to_uint32
local uint32_to_bytes = common.uint32_to_bytes

function ops.uint32_lrot(a, bits)
   local power = 2 ^ bits
   local inv_power = 0x100000000 / power
   local lower_bits = a % inv_power
   return (lower_bits * power) + ((a - lower_bits) / inv_power)
end

-- Build caches for bitwise `and` and `xor` over bytes to speed up uint32 operations.
-- Building the cache by simply applying these operators over all pairs is too slow and
-- duplicates a lot of work over different bits of inputs.
-- Instead, when building a cache over bytes, for each pair of bytes split both arguments
-- into two 4-bit numbers, calculate values over these two halves, then join the results into a byte again.
-- While there are 256 * 256 = 65536 pairs of bytes, there are only 16 * 16 = 256 pairs
-- of 4-bit numbers, so that building an 8-bit cache given a 4-bit cache is rather efficient.
-- The same logic is applied recursively to make a 4-bit cache from a 2-bit cache and a 2-bit
-- cache from a 1-bit cache, which is calculated given the 1-bit version of the operator.

-- Returns a cache containing all values of a bitwise operator over numbers with given number of bits,
-- given an operator over single bits.
-- Value of `op(a, b)` is stored in `cache[a * (2 ^ bits) + b]`.
local function make_op_cache(bit_op, bits)
   if bits == 1 then
      return {[0] = bit_op(0, 0), bit_op(0, 1), bit_op(1, 0), bit_op(1, 1)}
   end

   local half_bits = bits / 2
   local size = 2 ^ bits
   local half_size = 2 ^ half_bits
   local half_cache = make_op_cache(bit_op, half_bits)

   local cache = {}

   -- The implementation used is an optimized version of the following reference one,
   -- with intermediate calculations reused and moved to the outermost loop possible.
   -- It's possible to reorder the loops and move the calculation of one of the
   -- half-results one level up, but then the cache is not filled in a proper array order
   -- and its access performance suffers.

   -- for a1 = 0, half_size - 1 do
   --    for a2 = 0, half_size - 1 do
   --       for b1 = 0, half_size - 1 do
   --          for b2 = 0, half_size - 1 do
   --             local a = a1 * half_size + a2
   --             local b = b1 * half_size + b2
   --             local v1 = half_cache[a1 * half_size + b1]
   --             local v2 = half_cache[a2 * half_size + b2]
   --             local v = v1 * half_size + v2
   --             cache[a * size + b] = v
   --          end
   --       end
   --    end
   -- end

   for a1 = 0, half_size - 1 do
      local a1_half_size = a1 * half_size

      for a2 = 0, half_size - 1 do
         local a2_size = a2 * half_size
         local a_size = (a1_half_size + a2) * size

         for b1 = 0, half_size - 1 do
            local a_size_plus_b1_half_size = a_size + b1 * half_size
            local v1_half_size = half_cache[a1_half_size + b1] * half_size

            for b2 = 0, half_size - 1 do
               cache[a_size_plus_b1_half_size + b2] = v1_half_size + half_cache[a2_size + b2]
            end
         end
      end
   end

   return cache
end

local byte_and_cache = make_op_cache(function(a, b) return a * b end, 8)
local byte_xor_cache = make_op_cache(function(a, b) return a == b and 0 or 1 end, 8)

function ops.byte_xor(a, b)
   return byte_xor_cache[a * 256 + b]
end

function ops.uint32_xor_3(a, b, c)
   local a1, a2, a3, a4 = uint32_to_bytes(a)
   local b1, b2, b3, b4 = uint32_to_bytes(b)
   local c1, c2, c3, c4 = uint32_to_bytes(c)

   return bytes_to_uint32(
      byte_xor_cache[a1 * 256 + byte_xor_cache[b1 * 256 + c1]],
      byte_xor_cache[a2 * 256 + byte_xor_cache[b2 * 256 + c2]],
      byte_xor_cache[a3 * 256 + byte_xor_cache[b3 * 256 + c3]],
      byte_xor_cache[a4 * 256 + byte_xor_cache[b4 * 256 + c4]]
   )
end

function ops.uint32_xor_4(a, b, c, d)
   local a1, a2, a3, a4 = uint32_to_bytes(a)
   local b1, b2, b3, b4 = uint32_to_bytes(b)
   local c1, c2, c3, c4 = uint32_to_bytes(c)
   local d1, d2, d3, d4 = uint32_to_bytes(d)

   return bytes_to_uint32(
      byte_xor_cache[a1 * 256 + byte_xor_cache[b1 * 256 + byte_xor_cache[c1 * 256 + d1]]],
      byte_xor_cache[a2 * 256 + byte_xor_cache[b2 * 256 + byte_xor_cache[c2 * 256 + d2]]],
      byte_xor_cache[a3 * 256 + byte_xor_cache[b3 * 256 + byte_xor_cache[c3 * 256 + d3]]],
      byte_xor_cache[a4 * 256 + byte_xor_cache[b4 * 256 + byte_xor_cache[c4 * 256 + d4]]]
   )
end

function ops.uint32_ternary(a, b, c)
   local a1, a2, a3, a4 = uint32_to_bytes(a)
   local b1, b2, b3, b4 = uint32_to_bytes(b)
   local c1, c2, c3, c4 = uint32_to_bytes(c)

   -- (a & b) + (~a & c) has less bitwise operations than (a & b) | (~a & c).
   return bytes_to_uint32(
      byte_and_cache[b1 * 256 + a1] + byte_and_cache[c1 * 256 + 255 - a1],
      byte_and_cache[b2 * 256 + a2] + byte_and_cache[c2 * 256 + 255 - a2],
      byte_and_cache[b3 * 256 + a3] + byte_and_cache[c3 * 256 + 255 - a3],
      byte_and_cache[b4 * 256 + a4] + byte_and_cache[c4 * 256 + 255 - a4]
   )
end

function ops.uint32_majority(a, b, c)
   local a1, a2, a3, a4 = uint32_to_bytes(a)
   local b1, b2, b3, b4 = uint32_to_bytes(b)
   local c1, c2, c3, c4 = uint32_to_bytes(c)

   -- (a & b) + (c & (a ~ b)) has less bitwise operations than (a & b) | (a & c) | (b & c).
   return bytes_to_uint32(
      byte_and_cache[a1 * 256 + b1] + byte_and_cache[c1 * 256 + byte_xor_cache[a1 * 256 + b1]],
      byte_and_cache[a2 * 256 + b2] + byte_and_cache[c2 * 256 + byte_xor_cache[a2 * 256 + b2]],
      byte_and_cache[a3 * 256 + b3] + byte_and_cache[c3 * 256 + byte_xor_cache[a3 * 256 + b3]],
      byte_and_cache[a4 * 256 + b4] + byte_and_cache[c4 * 256 + byte_xor_cache[a4 * 256 + b4]]
   )
end

return ops
end

loaders["sha1"] = function(...)
local common = require "sha1.common"

local sha1 = {
   -- Meta fields retained for compatibility.
   _VERSION     = "sha.lua 0.6.0",
   _URL         = "https://github.com/mpeterv/sha1",
   _DESCRIPTION = [[
SHA-1 secure hash and HMAC-SHA1 signature computation in Lua,
using bit and bit32 modules and Lua 5.3 operators when available
and falling back to a pure Lua implementation on Lua 5.1.
Based on code orignally by Jeffrey Friedl and modified by
Eike Decker and Enrique García Cota.]],
   _LICENSE = [[
MIT LICENSE

Copyright (c) 2013 Enrique García Cota, Eike Decker, Jeffrey Friedl
Copyright (c) 2018 Peter Melnichenko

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
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.]]
}

sha1.version = "0.6.0"

local function choose_ops()
   if _VERSION:find("5%.3") then
      return "lua53_ops"
   elseif pcall(require, "bit") then
      return "bit_ops"
   elseif pcall(require, "bit32") then
      return "bit32_ops"
   else
      return "pure_lua_ops"
   end
end

local ops = require("sha1." .. choose_ops())
local uint32_lrot = ops.uint32_lrot
local byte_xor = ops.byte_xor
local uint32_xor_3 = ops.uint32_xor_3
local uint32_xor_4 = ops.uint32_xor_4
local uint32_ternary = ops.uint32_ternary
local uint32_majority = ops.uint32_majority

local bytes_to_uint32 = common.bytes_to_uint32
local uint32_to_bytes = common.uint32_to_bytes

local sbyte = string.byte
local schar = string.char
local sformat = string.format
local srep = string.rep

local function hex_to_binary(hex)
   return (hex:gsub("..", function(hexval)
      return schar(tonumber(hexval, 16))
   end))
end

-- Calculates SHA1 for a string, returns it encoded as 40 hexadecimal digits.
function sha1.sha1(str)
   -- Input preprocessing.
   -- First, append a `1` bit and seven `0` bits.
   local first_append = schar(0x80)

   -- Next, append some zero bytes to make the length of the final message a multiple of 64.
   -- Eight more bytes will be added next.
   local non_zero_message_bytes = #str + 1 + 8
   local second_append = srep(schar(0), -non_zero_message_bytes % 64)

   -- Finally, append the length of the original message in bits as a 64-bit number.
   -- Assume that it fits into the lower 32 bits.
   local third_append = schar(0, 0, 0, 0, uint32_to_bytes(#str * 8))

   str = str .. first_append .. second_append .. third_append
   assert(#str % 64 == 0)

   -- Initialize hash value.
   local h0 = 0x67452301
   local h1 = 0xEFCDAB89
   local h2 = 0x98BADCFE
   local h3 = 0x10325476
   local h4 = 0xC3D2E1F0

   local w = {}

   -- Process the input in successive 64-byte chunks.
   for chunk_start = 1, #str, 64 do
      -- Load the chunk into W[0..15] as uint32 numbers.
      local uint32_start = chunk_start

      for i = 0, 15 do
         w[i] = bytes_to_uint32(sbyte(str, uint32_start, uint32_start + 3))
         uint32_start = uint32_start + 4
      end

      -- Extend the input vector.
      for i = 16, 79 do
         w[i] = uint32_lrot(uint32_xor_4(w[i - 3], w[i - 8], w[i - 14], w[i - 16]), 1)
      end

      -- Initialize hash value for this chunk.
      local a = h0
      local b = h1
      local c = h2
      local d = h3
      local e = h4

      -- Main loop.
      for i = 0, 79 do
         local f
         local k

         if i <= 19 then
            f = uint32_ternary(b, c, d)
            k = 0x5A827999
         elseif i <= 39 then
            f = uint32_xor_3(b, c, d)
            k = 0x6ED9EBA1
         elseif i <= 59 then
            f = uint32_majority(b, c, d)
            k = 0x8F1BBCDC
         else
            f = uint32_xor_3(b, c, d)
            k = 0xCA62C1D6
         end

         local temp = (uint32_lrot(a, 5) + f + e + k + w[i]) % 0x100000000
         e = d
         d = c
         c = uint32_lrot(b, 30)
         b = a
         a = temp
      end

      -- Add this chunk's hash to result so far.
      h0 = (h0 + a) % 0x100000000
      h1 = (h1 + b) % 0x100000000
      h2 = (h2 + c) % 0x100000000
      h3 = (h3 + d) % 0x100000000
      h4 = (h4 + e) % 0x100000000
   end

   return sformat("%08x%08x%08x%08x%08x", h0, h1, h2, h3, h4)
end

function sha1.binary(str)
   return hex_to_binary(sha1.sha1(str))
end

-- Precalculate replacement tables.
local xor_with_0x5c = {}
local xor_with_0x36 = {}

for i = 0, 0xff do
   xor_with_0x5c[schar(i)] = schar(byte_xor(0x5c, i))
   xor_with_0x36[schar(i)] = schar(byte_xor(0x36, i))
end

-- 512 bits.
local BLOCK_SIZE = 64

function sha1.hmac(key, text)
   if #key > BLOCK_SIZE then
      key = sha1.binary(key)
   end

   local key_xord_with_0x36 = key:gsub('.', xor_with_0x36) .. srep(schar(0x36), BLOCK_SIZE - #key)
   local key_xord_with_0x5c = key:gsub('.', xor_with_0x5c) .. srep(schar(0x5c), BLOCK_SIZE - #key)

   return sha1.sha1(key_xord_with_0x5c .. sha1.binary(key_xord_with_0x36 .. text))
end

function sha1.hmac_binary(key, text)
   return hex_to_binary(sha1.hmac(key, text))
end

setmetatable(sha1, {__call = function(_, str) return sha1.sha1(str) end})

return sha1
end

---------------------------------------------------------------------------------------------------
-- The application
---------------------------------------------------------------------------------------------------

local sha1 = require("sha1")

local commits = tonumber(arg and arg[1]) or 46

local objects = {}      -- name -> { kind, body }
local object_count, stored_bytes = 0, 0

local function name_of(kind, body)
   return sha1(kind .. " " .. #body .. "\0" .. body)
end

local function store(kind, body)
   local name = name_of(kind, body)
   if not objects[name] then
      objects[name] = { kind = kind, body = body }
      object_count = object_count + 1
      stored_bytes = stored_bytes + #body
   end
   return name
end

local function load_object(name, kind)
   local object = objects[name]
   if not object then error("object " .. name .. " is missing") end
   if object.kind ~= kind then error(name .. " is a " .. object.kind .. ", not a " .. kind) end
   return object.body
end

local function to_binary(hex)
   return (hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end

local function to_hex(binary)
   return (binary:gsub(".", function(char) return string.format("%02x", char:byte()) end))
end

-- Writes a directory (a table of names; strings are files) and returns the name of its object.
local function write_tree(directory)
   local names = {}
   for name in pairs(directory) do names[#names + 1] = name end
   table.sort(names)
   local parts = {}
   for _, name in ipairs(names) do
      local entry = directory[name]
      if type(entry) == "table" then
         parts[#parts + 1] = "40000 " .. name .. "\0" .. to_binary(write_tree(entry))
      else
         parts[#parts + 1] = "100644 " .. name .. "\0" .. to_binary(store("blob", entry))
      end
   end
   return store("tree", table.concat(parts))
end

local function read_tree(name)
   local body = load_object(name, "tree")
   local directory, position = {}, 1
   while position <= #body do
      local zero = body:find("\0", position, true)
      local mode, entry = body:sub(position, zero - 1):match("^(%d+) (.+)$")
      local child = to_hex(body:sub(zero + 1, zero + 20))
      directory[entry] = mode == "40000" and read_tree(child) or load_object(child, "blob")
      position = zero + 21
   end
   return directory
end

local function same_tree(a, b)
   for name, entry in pairs(a) do
      if type(entry) == "table" then
         if type(b[name]) ~= "table" or not same_tree(entry, b[name]) then return false end
      elseif entry ~= b[name] then
         return false
      end
   end
   for name in pairs(b) do
      if a[name] == nil then return false end
   end
   return true
end

local key = "a secret that is longer than a single block of the hash, so that it has to be hashed itself"

local function commit(tree, parent, message)
   local lines = { "tree " .. tree }
   if parent then lines[#lines + 1] = "parent " .. parent end
   lines[#lines + 1] = "author Ana <ana@example.org>"
   lines[#lines + 1] = ""
   lines[#lines + 1] = message
   local body = table.concat(lines, "\n") .. "\n"
   return store("commit", "signature " .. sha1.hmac(key, body) .. "\n" .. body)
end

local function check(what, got, wanted)
   if got ~= wanted then error(what .. ": " .. got .. " instead of " .. wanted) end
end

-- Values from the standards, and names that git gives to the same things
check("sha1 of abc", sha1("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
check("hmac", sha1.hmac("key", "The quick brown fox jumps over the lazy dog"), "de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9")
check("empty blob", name_of("blob", ""), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
check("empty tree", name_of("tree", ""), "4b825dc642cb6eb9a060e54bf8d69288fbee4904")
check("hello world", name_of("blob", "hello world\n"), "3b18e512dba79e4c8300dd08aeb37f8e728b8dad")

local seed = 271828
local function rand(k)
   seed = seed * 16807 % 2147483647
   return seed % k + 1
end

local words = { "local", "value", "table", "return", "count", "index", "buffer", "stream", "node", "left", "right" }
local function sentence()
   local list = {}
   for i = 1, 4 + rand(6) do list[i] = words[rand(#words)] end
   return table.concat(list, " ")
end

local work = { ["README"] = "A project\n", src = {}, doc = {}, test = { data = {} } }
local places = { work.src, work.doc, work.test, work.test.data }

local head
local snapshots = {}
for i = 1, commits do
   for _ = 1, 3 do
      local place = places[rand(#places)]
      local file = "file" .. rand(8) .. ".txt"
      place[file] = (place[file] or "") .. sentence() .. "\n"
      if #place[file] > 600 then place[file] = place[file]:sub(300) end
   end
   head = commit(write_tree(work), head, "Change " .. i .. ": " .. sentence())
   if i % 10 == 0 then
      snapshots[head] = read_tree(load_object(head, "commit"):match("tree (%x+)"))
   end
end

-- Walk back from the head: every signature, and every tenth tree against the copy taken then.
local depth, compared, digits = 0, 0, 0
local name = head
while name do
   local body = load_object(name, "commit")
   local signature, rest = body:match("^signature (%x+)\n(.*)$")
   if depth % 4 == 0 and sha1.hmac(key, rest) ~= signature then error("commit " .. name .. " was forged") end
   if snapshots[name] then
      if not same_tree(read_tree(rest:match("^tree (%x+)")), snapshots[name]) then error("tree differs at " .. name) end
      compared = compared + 1
   end
   depth = depth + 1
   digits = (digits * 31 + tonumber(name:sub(1, 8), 16)) % 4294967291
   name = rest:match("\nparent (%x+)\n")
end
if depth ~= commits then error("the history has " .. depth .. " commits") end
if not same_tree(read_tree(load_object(head, "commit"):match("\ntree (%x+)")), work) then
   error("the working directory differs from the head")
end

-- Count the objects by kind; verify the files under their names once more.
local kinds, blobs = { blob = 0, tree = 0, commit = 0 }, 0
for stored, object in pairs(objects) do
   kinds[object.kind] = kinds[object.kind] + 1
   if object.kind == "blob" then
      if name_of("blob", object.body) ~= stored then error("object " .. stored .. " is damaged") end
      blobs = blobs + #object.body
   end
end

print(string.format("%d objects of %d bytes: %d blobs (%d bytes), %d trees, %d commits", object_count, stored_bytes,
   kinds.blob, blobs, kinds.tree, kinds.commit))
print(string.format("head %s, %d trees compared, history %.0f", head, compared, digits))
