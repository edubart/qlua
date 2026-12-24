--@ numeric small=3
-- SHA-256 (FIPS 180-4) of generated messages.
-- The source below names its bit operations in capitals.  They become Lua's
-- operators where these exist, and elsewhere calls of LuaJIT's 'bit' library,
-- which LuaJIT compiles inline.

local native = {   -- (bits above the 32nd do no harm: WORD drops them)
  ROR = "($1 >> $2 | $1 << 32 - $2)", SHR = "($1 >> $2)", SHL = "($1 << $2)",
  AND = "($1 & $2)", OR = "($1 | $2)", XOR = "($1 ~ $2)",
  WORD = "($1 & 0xffffffff)",
}
local bitlib = {
  ROR = "ror($1, $2)", SHR = "shr($1, $2)", SHL = "shl($1, $2)",
  AND = "band($1, $2)", OR = "bor($1, $2)", XOR = "bxor($1, $2)",
  WORD = "tobit($1)",
}

local source = [[
local bit = ...
local ror, shr, shl, band, bor, bxor, tobit
if bit then
  ror, shr, shl = bit.ror, bit.rshift, bit.lshift
  band, bor, bxor, tobit = bit.band, bit.bor, bit.bxor, bit.tobit
end
local byte, char, rep, format = string.byte, string.char, string.rep, string.format

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local w = {}   -- the message schedule

local function block(H, msg, pos)
  for i = 1, 16 do
    local b1, b2, b3, b4 = byte(msg, pos, pos + 3)
    w[i] = WORD(OR(OR(SHL(b1, 24), SHL(b2, 16)), OR(SHL(b3, 8), b4)))
    pos = pos + 4
  end
  for i = 17, 64 do
    local x, y = w[i - 15], w[i - 2]
    local s0 = WORD(XOR(XOR(ROR(x, 7), ROR(x, 18)), SHR(x, 3)))
    local s1 = WORD(XOR(XOR(ROR(y, 17), ROR(y, 19)), SHR(y, 10)))
    w[i] = WORD(w[i - 16] + s0 + w[i - 7] + s1)
  end
  local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
  for i = 1, 64 do
    local s1 = WORD(XOR(XOR(ROR(e, 6), ROR(e, 11)), ROR(e, 25)))
    local s0 = WORD(XOR(XOR(ROR(a, 2), ROR(a, 13)), ROR(a, 22)))
    local t = h + s1 + XOR(g, AND(e, XOR(f, g))) + K[i] + w[i]
    h, g, f, e = g, f, e, WORD(d + t)
    d, c, b, a = c, b, a, WORD(t + s0 + XOR(AND(a, XOR(b, c)), AND(b, c)))
  end
  H[1], H[2], H[3], H[4] = WORD(H[1] + a), WORD(H[2] + b), WORD(H[3] + c), WORD(H[4] + d)
  H[5], H[6], H[7], H[8] = WORD(H[5] + e), WORD(H[6] + f), WORD(H[7] + g), WORD(H[8] + h)
end

local function sha256(msg)
  local bits = #msg * 8   -- (below 2^32 here)
  local tail = ""
  for _ = 1, 4 do
    tail = char(bits % 256) .. tail
    bits = (bits - bits % 256) / 256
  end
  msg = msg .. "\128" .. rep("\0", (55 - #msg) % 64 + 4) .. tail
  local H = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
              0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
  for i = 1, 8 do H[i] = WORD(H[i]) end
  for pos = 1, #msg, 64 do block(H, msg, pos) end
  local out = {}
  for i = 1, 8 do out[i] = format("%08x", H[i] % 4294967296) end
  return table.concat(out)
end

assert(sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
assert(sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
assert(sha256("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") ==
       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")

local N = tonumber(arg and arg[1]) or 240
local digest = "start"
for _ = 1, N do digest = sha256(rep(digest, 400)) end
print("sha256 " .. digest)
]]

local bit = rawget(_G, "bit")
local ops = bit and bitlib or native

-- 'NAME(a, b)' becomes the text of NAME for this engine
local function expand(s)
  return (s:gsub("(%u%u+)(%b())", function(name, list)
    local args, arg = {}, ""
    for piece in (expand(list:sub(2, -2)) .. ","):gmatch("([^,]*),") do
      arg = arg .. piece
      local _, open = arg:gsub("%(", "")
      local _, close = arg:gsub("%)", "")
      if open == close then args[#args + 1] = arg; arg = "" else arg = arg .. "," end
    end
    return (ops[name]:gsub("%$(%d) ?", function(i) return args[tonumber(i)] .. " " end))
  end))
end
assert((loadstring or load)(expand(source)))(bit)
