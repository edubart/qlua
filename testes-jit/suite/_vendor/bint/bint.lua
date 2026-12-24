--[[--
lua-bint - v0.7.1 - 22/Dec/2026
Eduardo Bart - edub4rt@gmail.com
https://github.com/edubart/lua-bint

Small portable arbitrary-precision integer arithmetic library in pure Lua for
computing with large integers.

Different from most arbitrary-precision integer libraries in pure Lua out there this one
uses an array of lua integers as underlying data-type in its implementation instead of
using strings or large tables, this make it efficient for working with fixed width integers
and to make bitwise operations.

## Design goals

The main design goal of this library is to be small, correct, self contained and use few
resources while retaining acceptable performance and feature completeness.

The library is designed to follow recent Lua integer semantics, this means that
integer overflow wraps around,
signed integers are implemented using two-complement arithmetic rules,
integer division operations rounds towards minus infinity,
any mixed operations with float numbers promotes the value to a float,
and the usual division/power operation always promotes to floats.

The library is designed to be possible to work with only unsigned integer arithmetic
when using the proper methods.

All the lua arithmetic operators (+, -, *, //, /, %) and bitwise operators (&, |, ~, <<, >>)
are implemented as metamethods.

The integer size must be fixed in advance and the library is designed to be more efficient when
working with integers of sizes between 64-4096 bits. If you need to work with really huge numbers
without size restrictions then use another library. This choice has been made to have more efficiency
in that specific size range.

## Usage

First on you should require the bint file including how many bits the bint module will work with,
by calling the returned function from the require, for example:

```lua
local bint = require 'bint'(1024)
```

For more information about its arguments see @{newmodule}.
Then when you need create a bint, you can use one of the following functions:

* @{bint.fromuinteger} (convert from lua integers, but read as unsigned integer)
* @{bint.frominteger} (convert from lua integers, preserving the sign)
* @{bint.frombase} (convert from arbitrary bases, like hexadecimal)
* @{bint.fromstring} (convert from arbitrary string, support binary/hexadecimal/decimal)
* @{bint.trunc} (convert from lua numbers, truncating the fractional part)
* @{bint.new} (convert from anything, asserts on invalid integers)
* @{bint.tobint} (convert from anything, returns nil on invalid integers)
* @{bint.parse} (convert from anything, returns a lua number as fallback)
* @{bint.zero}
* @{bint.one}
* `bint`

You can also call `bint` as it is an alias to `bint.new`.
In doubt use @{bint.new} to create a new bint.

Then you can use all the usual lua numeric operations on it,
all the arithmetic metamethods are implemented.
When you are done computing and need to get the result,
get the output from one of the following functions:

* @{bint.touinteger} (convert to a lua integer, wraps around as an unsigned integer)
* @{bint.tointeger} (convert to a lua integer, wraps around, preserves the sign)
* @{bint.tonumber} (convert to lua float, losing precision)
* @{bint.tobase} (convert to a string in any base)
* @{bint.__tostring} (convert to a string in base 10)
* @{bint.__concat} (concatenate as a string in base 10)

To output a very large integer with no loss you probably want to use @{bint.tobase}
or call `tostring` to get a string representation.

## Precautions

All library functions can be mixed with lua numbers,
this makes easy to mix operations between bints and lua numbers,
however the user should take care in some situations:

* Don't mix integers and float operations if you want to work with integers only,
floats that can be represented by a lua integer are treated as integers.
* Don't use the regular equal operator ('==') to compare values from this library,
unless you know in advance that both values are of the same primitive type,
otherwise it will always return false, use @{bint.eq} to be safe.
* Don't pass fractional numbers to functions that an integer is expected
* Don't mix operations between bint classes with different sizes as this is not supported, most
operations will throw errors and the equal operator ('==') will always return false.
* Remember that casting back to lua integers or numbers precision can be lost.
* For dividing while preserving integers use the @{bint.__idiv} (the '//' operator).
* For doing power operation preserving integers use the @{bint.ipow} function.
* Configure the proper integer size you intend to work with, otherwise large integers may wrap around.

## License

MIT, see end of file.

]]

-- Returns number of bits of the internal lua integer type.
local function luainteger_bitsize()
  local n, i = -1, 0
  repeat
    n, i = n >> 16, i + 16
  until n==0
  return i
end

local getmetatable, setmetatable = getmetatable, setmetatable
local assert, type, tonumber, tostring = assert, type, tonumber, tostring
local math_type = math.type
local math_floor = math.floor
local math_abs = math.abs
local math_ceil = math.ceil
local math_modf = math.modf
local math_maxinteger = math.maxinteger
local math_tointeger = math.tointeger
local math_max = math.max
local math_min = math.min
local string_format = string.format
local table_concat = table.concat
local table_move = table.move
local table_unpack = table.unpack

local memo = {}








local function newmodule(bits, wordbits)

local intbits = luainteger_bitsize()
bits = bits or 256
wordbits = wordbits or (intbits // 2)
bits, wordbits = bits | 0, wordbits | 0 


local memoindex = bits * 64 + wordbits
if memo[memoindex] and memo[memoindex].bits == bits then
  return memo[memoindex]
end


assert(wordbits >= 8, 'wordbits must be at least 8')
assert(bits % wordbits == 0, 'bitsize is not multiple of word bitsize')
assert(wordbits <= intbits // 2, 'word bitsize must be half of the lua integer bitsize')
assert(bits >= 64, 'bitsize must be >= 64')
assert(bits % 8 == 0, 'bitsize must be multiple of 8')


local bint = {}
bint.__index = bint


bint.bits = bits


local BINT_BITS = bits
local BINT_BYTES = bits // 8
local BINT_WORDBITS = wordbits
local BINT_SIZE = BINT_BITS // BINT_WORDBITS
local BINT_WORDMAX = (1 << BINT_WORDBITS) - 1
local BINT_WORDMSB = (1 << (BINT_WORDBITS - 1))
local BINT_INTSIZE = (intbits + BINT_WORDBITS - 1) // BINT_WORDBITS 
local BINT_LEPACKFMT = '<'..('I'..(wordbits // 8)):rep(BINT_SIZE)
local BINT_MATHMININTEGER, BINT_MATHMAXINTEGER
local BINT_MININTEGER



local function bint_fromwords(words)
  if BINT_SIZE <= 4096 then
    return setmetatable({table_unpack(words)}, bint)
  end
  return setmetatable(table_move(words, 1, BINT_SIZE, 1, {}), bint)
end


local ZERO_WORDS = {}
for i=1,BINT_SIZE do
  ZERO_WORDS[i] = 0
end


function bint.zero()
  return bint_fromwords(ZERO_WORDS)
end
local bint_zero = bint.zero


function bint.one()
  local x = bint_zero()
  x[1] = 1
  return x
end
local bint_one = bint.one


local function tointeger(x)
  return math_tointeger(tonumber(x))
end






function bint.fromuinteger(x)
  x = tointeger(x)
  if x then
    local n = bint_zero()
    for i=1,BINT_INTSIZE do
      n[i] = x & BINT_WORDMAX
      x = x >> BINT_WORDBITS
    end
    return n
  end
  return nil
end
local bint_fromuinteger = bint.fromuinteger





function bint.frominteger(x)
  x = tointeger(x)
  if x then
    local n = bint_zero()
    for i=1,x < 0 and BINT_SIZE or BINT_INTSIZE do
      n[i] = x & BINT_WORDMAX
      x = x // (BINT_WORDMAX + 1) 
    end
    return n
  end
  return nil
end
local bint_frominteger = bint.frominteger


local function getbasestep(base)
  local step, basepow = 0, 1
  local limit = (BINT_WORDMSB - 1) // base
  repeat
    step = step + 1
    basepow = basepow * base
  until basepow >= limit
  return step, basepow
end







function bint.frombase(s, base)
  if type(s) ~= 'string' then
    return nil
  end
  base = tointeger(base or 10)
  if not (base and base >= 2 and base <= 36) then
    
    return nil
  end
  local step, basepow = getbasestep(base)
  if #s <= step * (intbits // BINT_WORDBITS) then
    
    return bint_frominteger(tonumber(s, base))
  end
  local sign, int = s:match('^%s*([+-]?)(%w+)%s*$')
  if not (sign and int) then
    
    return nil
  end
  local n = bint_zero()
  for i=(#int - 1) % step + 1,#int,step do 
    local carry = tonumber(int:sub(math_max(i-step+1, 1), i), base)
    if not carry then
      
      return nil
    end
    
    for j=1,math_min((i - 1) // step + 1, BINT_SIZE) do
      carry = carry + n[j] * basepow
      n[j] = carry & BINT_WORDMAX
      carry = carry >> BINT_WORDBITS
    end
  end
  if sign == '-' then
    n:_unm()
  end
  return n
end
local bint_frombase = bint.frombase






function bint.fromstring(s)
  if type(s) ~= 'string' then
    return nil
  end
  if s:find('^%s*[+-]?[0-9]+%s*$') then
    return bint_frombase(s, 10)
  elseif s:find('^%s*[+-]?0[xX][0-9a-fA-F]+%s*$') then
    return bint_frombase(s:gsub('0[xX]', '', 1), 16)
  elseif s:find('^%s*[+-]?0[bB][01]+%s*$') then
    return bint_frombase(s:gsub('0[bB]', '', 1), 2)
  end
  return nil
end
local bint_fromstring = bint.fromstring





function bint.fromle(buffer)
  assert(type(buffer) == 'string', 'buffer is not a string')
  if BINT_WORDBITS % 8 ~= 0 then 
    return bint_frombase(newmodule(BINT_BITS, 8).fromle(buffer):tobase(16), 16)
  end
  if #buffer < BINT_BYTES then 
    buffer = buffer..('\x00'):rep(BINT_BYTES - #buffer)
  end
  local x = setmetatable({BINT_LEPACKFMT:unpack(buffer)}, bint)
  x[BINT_SIZE+1] = nil 
  return x
end





function bint.frombe(buffer)
  assert(type(buffer) == 'string', 'buffer is not a string')
  if BINT_WORDBITS % 8 ~= 0 then 
    return bint_frombase(newmodule(BINT_BITS, 8).frombe(buffer):tobase(16), 16)
  end
  if #buffer < BINT_BYTES then 
    buffer = ('\x00'):rep(BINT_BYTES - #buffer)..buffer
  end
  local x = setmetatable({BINT_LEPACKFMT:unpack(buffer:reverse())}, bint)
  x[BINT_SIZE+1] = nil 
  return x
end







function bint.new(x)
  if getmetatable(x) ~= bint then
    local ty = type(x)
    if ty == 'number' then
      x = bint_frominteger(x)
    else 
      x = bint_fromstring(x)
    end
    assert(x, 'value cannot be represented by a bint')
    return x
  end
  
  return bint_fromwords(x)
end
local bint_new = bint.new








function bint.tobint(x, clone)
  if getmetatable(x) == bint then
    if not clone then
      return x
    end
    
    return bint_fromwords(x)
  end
  local ty = type(x)
  if ty == 'number' then
    return bint_frominteger(x)
  elseif ty == 'string' then
    return bint_fromstring(x)
  end
  return nil
end
local tobint = bint.tobint









function bint.parse(x, clone)
  local i = tobint(x, clone)
  if i then
    return i
  end
  return tonumber(x)
end
local bint_parse = bint.parse








function bint.touinteger(x)
  if getmetatable(x) == bint then
    local n = 0
    for i=BINT_INTSIZE,1,-1 do
      n = (n << BINT_WORDBITS) | x[i]
    end
    return n
  end
  return tointeger(x)
end
local bint_touinteger = bint.touinteger







function bint.tointeger(x)
  return bint_touinteger(x) 
end
local bint_tointeger = bint.tointeger



local function bint_assert_tointeger(x, wrap)
  if getmetatable(x) == bint then
    local n, neg = 0, x:isneg()
    x = neg and -x or x
    for i=BINT_SIZE,1,-1 do
      if n > (math_maxinteger >> BINT_WORDBITS) then
        n = wrap and bint.umod(x, BINT_BITS):tointeger() or math_maxinteger
        break
      end
      n = (n << BINT_WORDBITS) | x[i]
    end
    return neg and -n or n
  end
  x = tointeger(x)
  if not x then
    error('value has no integer representation')
  end
  return x
end







function bint.tonumber(x)
  if getmetatable(x) == bint then
    if x <= BINT_MATHMAXINTEGER and x >= BINT_MATHMININTEGER then
      return bint_tointeger(x)
    end
    return tonumber(tostring(x))
  end
  return tonumber(x)
end
local bint_tonumber = bint.tonumber


local BASE_LETTERS = {}
do
  for i=1,36 do
    BASE_LETTERS[i-1] = ('0123456789abcdefghijklmnopqrstuvwxyz'):sub(i,i)
  end
end










function bint.tobase(x, base, unsigned)
  x = tobint(x)
  if not x then
    
    return nil
  end
  base = tointeger(base or 10)
  if not (base and base >= 2 and base <= 36) then
    
    return nil
  end
  if unsigned == nil then
    unsigned = base ~= 10
  end
  local isxneg = x:isneg()
  if (base == 10 and not unsigned) or (base == 16 and unsigned and not isxneg) then
    if x <= BINT_MATHMAXINTEGER and x >= BINT_MATHMININTEGER then
      
      local n = bint_tointeger(x)
      return base == 10 and tostring(n) or string_format('%x', n)
    end
  end
  local ss = {}
  local neg = not unsigned and isxneg
  x = neg and x:abs() or bint_new(x)
  if x:iszero() then
    return '0'
  end
  local step, basepow = getbasestep(base)
  
  local size = BINT_SIZE
  repeat
    
    local carry = 0
    for i=size,1,-1 do
      carry = (carry << BINT_WORDBITS) | x[i]
      x[i] = carry // basepow
      carry = carry % basepow
    end
    
    while size > 0 and x[size] == 0 do
      size = size - 1
    end
    
    for _=1,step do
      if size == 0 and carry == 0 then
        
        break
      end
      ss[#ss+1] = BASE_LETTERS[carry % base]
      carry = carry // base
    end
  until size == 0
  if neg then
    ss[#ss+1] = '-'
  end
  return table_concat(ss):reverse() 
end

local function bint_assert_convert(x)
  return getmetatable(x) == bint and x or assert(tobint(x), 'value has no integer representation')
end






function bint.tole(x, trim)
  x = bint_assert_convert(x)
  if BINT_WORDBITS % 8 ~= 0 then 
    return newmodule(BINT_BITS, 8).frombase(x:tobase(16), 16):tole(trim)
  end
  local s = BINT_LEPACKFMT:pack(table_unpack(x))
  if trim then
    s = s:reverse():gsub('^\x00+', ''):reverse() 
    if s == '' then
      s = '\x00'
    end
  end
  return s
end






function bint.tobe(x, trim)
  x = bint_assert_convert(x)
  if BINT_WORDBITS % 8 ~= 0 then 
    return newmodule(BINT_BITS, 8).frombase(x:tobase(16), 16):tobe(trim)
  end
  local s = BINT_LEPACKFMT:pack(table_unpack(x)):reverse()
  if trim then
    s = s:gsub('^\x00+', '')
    if s == '' then
      s = '\x00'
    end
  end
  return s
end



function bint.iszero(x)
  if getmetatable(x) == bint then
    for i=1,BINT_SIZE do
      if x[i] ~= 0 then
        return false
      end
    end
    return true
  end
  return x == 0
end



function bint.isone(x)
  if getmetatable(x) == bint then
    if x[1] ~= 1 then
      return false
    end
    for i=2,BINT_SIZE do
      if x[i] ~= 0 then
        return false
      end
    end
    return true
  end
  return x == 1
end



function bint.isminusone(x)
  if getmetatable(x) == bint then
    for i=1,BINT_SIZE do
      if x[i] ~= BINT_WORDMAX then
        return false
      end
    end
    return true
  end
  return x == -1
end
local bint_isminusone = bint.isminusone



function bint.isbint(x)
  return getmetatable(x) == bint
end



function bint.isintegral(x)
  return getmetatable(x) == bint or math_type(x) == 'integer'
end



function bint.isnumeric(x)
  return getmetatable(x) == bint or type(x) == 'number'
end





function bint.type(x)
  if getmetatable(x) == bint then
    return 'bint'
  end
  return math_type(x)
end




function bint.isneg(x)
  if getmetatable(x) == bint then
    return x[BINT_SIZE] & BINT_WORDMSB ~= 0
  end
  return x < 0
end
local bint_isneg = bint.isneg



function bint.ispos(x)
  if getmetatable(x) == bint then
    return not x:isneg() and not x:iszero()
  end
  return x > 0
end



function bint.iseven(x)
  if getmetatable(x) == bint then
    return x[1] & 1 == 0
  end
  return math_abs(x) % 2 == 0
end



function bint.isodd(x)
  if getmetatable(x) == bint then
    return x[1] & 1 == 1
  end
  return math_abs(x) % 2 == 1
end


function bint.maxinteger()
  local x = bint_zero()
  for i=1,BINT_SIZE-1 do
    x[i] = BINT_WORDMAX
  end
  x[BINT_SIZE] = BINT_WORDMAX ~ BINT_WORDMSB
  return x
end


function bint.mininteger()
  local x = bint_zero()
  x[BINT_SIZE] = BINT_WORDMSB
  return x
end


function bint:_shlone()
  local wordbitsm1 = BINT_WORDBITS - 1
  for i=BINT_SIZE,2,-1 do
    self[i] = ((self[i] << 1) | (self[i-1] >> wordbitsm1)) & BINT_WORDMAX
  end
  self[1] = (self[1] << 1) & BINT_WORDMAX
  return self
end


function bint:_shrone()
  local wordbitsm1 = BINT_WORDBITS - 1
  for i=1,BINT_SIZE-1 do
    self[i] = ((self[i] >> 1) | (self[i+1] << wordbitsm1)) & BINT_WORDMAX
  end
  self[BINT_SIZE] = self[BINT_SIZE] >> 1
  return self
end


function bint:_inc()
  for i=1,BINT_SIZE do
    local v = (self[i] + 1) & BINT_WORDMAX
    self[i] = v
    if v ~= 0 then 
      break
    end
  end
  return self
end



function bint.inc(x)
  local ix = tobint(x, true)
  if ix then
    return ix:_inc()
  end
  return x + 1
end


function bint:_dec()
  for i=1,BINT_SIZE do
    local v = (self[i] - 1) & BINT_WORDMAX
    self[i] = v
    if v ~= BINT_WORDMAX then 
      break
    end
  end
  return self
end



function bint.dec(x)
  local ix = tobint(x, true)
  if ix then
    return ix:_dec()
  end
  return x - 1
end




function bint:_assign(y)
  y = bint_assert_convert(y)
  for i=1,BINT_SIZE do
    self[i] = y[i]
  end
  return self
end


function bint:_abs()
  if self:isneg() then
    self:_unm()
  end
  return self
end



function bint.abs(x)
  local ix = tobint(x, true)
  if ix then
    return ix:_abs()
  end
  return math_abs(x)
end
local bint_abs = bint.abs




function bint.floor(x)
  if getmetatable(x) == bint then
    return bint_new(x)
  end
  return bint_new(math_floor(tonumber(x)))
end




function bint.ceil(x)
  if getmetatable(x) == bint then
    return bint_new(x)
  end
  return bint_new(math_ceil(tonumber(x)))
end




function bint.bwrap(x, y)
  x, y = bint_assert_convert(x), bint_assert_tointeger(y)
  if y <= 0 then
    return bint_zero()
  end
  x = bint_new(x)
  
  local last = y // BINT_WORDBITS + 1
  for i=last,BINT_SIZE do
    x[i] = i == last and x[i] & ((1 << (y % BINT_WORDBITS)) - 1) or 0
  end
  return x
end




function bint.brol(x, y)
  x, y = bint_assert_convert(x), bint_assert_tointeger(y, true) % BINT_BITS
  return (x << y):_bor(x >> (BINT_BITS - y))
end




function bint.bror(x, y)
  x, y = bint_assert_convert(x), bint_assert_tointeger(y, true) % BINT_BITS
  return (x >> y):_bor(x << (BINT_BITS - y))
end





function bint.trunc(x)
  if getmetatable(x) ~= bint then
    x = tonumber(x)
    return x and bint_frominteger((math_modf(x)))
  end
  return bint_new(x)
end





function bint.max(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    return bint_new(ix > iy and ix or iy)
  end
  return bint_parse(math_max(x, y), true)
end





function bint.min(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    return bint_new(ix < iy and ix or iy)
  end
  return bint_parse(math_min(x, y), true)
end




function bint:_add(y)
  y = bint_assert_convert(y)
  local carry = 0
  for i=1,BINT_SIZE do
    local tmp = self[i] + y[i] + carry
    carry = tmp >> BINT_WORDBITS
    self[i] = tmp & BINT_WORDMAX
  end
  return self
end




function bint.__add(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    local z = bint_zero()
    local carry = 0
    for i=1,BINT_SIZE do
      local tmp = ix[i] + iy[i] + carry
      carry = tmp >> BINT_WORDBITS
      z[i] = tmp & BINT_WORDMAX
    end
    return z
  end
  return bint_tonumber(x) + bint_tonumber(y)
end




function bint:_sub(y)
  y = bint_assert_convert(y)
  local borrow = 0
  for i=1,BINT_SIZE do
    local res = self[i] - y[i] - borrow
    self[i] = res & BINT_WORDMAX
    borrow = (res >> BINT_WORDBITS) & 1
  end
  return self
end




function bint.__sub(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    local z = bint_zero()
    local borrow = 0
    for i=1,BINT_SIZE do
      local res = ix[i] - iy[i] - borrow
      z[i] = res & BINT_WORDMAX
      borrow = (res >> BINT_WORDBITS) & 1
    end
    return z
  end
  return bint_tonumber(x) - bint_tonumber(y)
end


local function getsize(x)
  for i=BINT_SIZE,2,-1 do
    if x[i] ~= 0 then
      return i
    end
  end
  return 1
end




function bint.__mul(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    local z = bint_zero()
    local xsize, ysize = getsize(ix), getsize(iy)
    if ysize == 1 then 
      ix, iy, xsize, ysize = iy, ix, 1, xsize
    end
    local ystart = 1
    while ystart < ysize and iy[ystart] == 0 do 
      ystart = ystart + 1
    end
    local wordmax, nbits, size = BINT_WORDMAX, BINT_WORDBITS, BINT_SIZE 
    for j=0,xsize-1 do
      local a = ix[j+1]
      if a ~= 0 then
        
        local carry, last = 0, j + ysize
        for i=j+ystart,last < size and last or size do
          carry = carry + a * iy[i-j] + z[i]
          z[i] = carry & wordmax
          carry = carry >> nbits
        end
        if last < size then 
          z[last+1] = carry
        end
      end
    end
    return z
  end
  return bint_tonumber(x) * bint_tonumber(y)
end




function bint.__eq(x, y)
  if getmetatable(x) ~= getmetatable(y) then 
    return false
  end
  for i=1,BINT_SIZE do
    if x[i] ~= y[i] then
      return false
    end
  end
  return true
end


local function bint_fromfloat(x)
  if math_type(x) == 'float' and x % 1 == 0 and x >= -2.0^(BINT_BITS-1) and x < 2.0^(BINT_BITS-1) then
    local n, ax = bint_zero(), math_abs(x)
    for i=1,BINT_SIZE do
      n[i] = ax % (BINT_WORDMAX + 1) | 0
      ax = ax // (BINT_WORDMAX + 1)
    end
    return x < 0 and n:_unm() or n
  end
end





local function bint_tocomparable(x, y)
  if getmetatable(x) == bint and type(y) ~= 'string' then
    local n, neg = 0.0, bint_isneg(x)
    if y > -2.0^(BINT_BITS-1) and y < 2.0^(BINT_BITS-1) then
      x = neg and -x or x
      for i=BINT_SIZE,1,-1 do
        n = n * (BINT_WORDMAX + 1) + x[i]
      end
    end
    return neg and -n or n
  end
  return bint_tonumber(x)
end




function bint.eq(x, y)
  local ix, iy = tobint(x) or bint_fromfloat(x), tobint(y) or bint_fromfloat(y)
  if ix and iy then
    return ix == iy
  end
  return x == y
end
local bint_eq = bint.eq










function bint.udivmod(x, y)
  local nume = bint_new(x)
  local deno = bint_assert_convert(y)
  local numesize, denosize = getsize(nume), getsize(deno)
  local top = deno[denosize]
  if denosize == 1 and top < BINT_WORDMSB then
    
    assert(top ~= 0, 'attempt to divide by zero')
    local rema = 0
    for i=numesize,1,-1 do
      local carry = (rema << BINT_WORDBITS) | nume[i]
      nume[i] = carry // top
      rema = carry % top
    end
    return nume, bint_fromuinteger(rema)
  end
  
  local shift = BINT_WORDBITS + 1
  while top < BINT_WORDMSB do
    top, shift = top << 1, shift - 1
  end
  
  local shift1, shift2 = BINT_WORDBITS - shift, 2*BINT_WORDBITS - shift
  
  
  local lead = (deno[denosize-2] or 0) >> shift | (deno[denosize-1] or 0) << shift1 | deno[denosize] << shift2
  local high, frac = (lead >> BINT_WORDBITS) + 1, BINT_WORDMAX - (lead & BINT_WORDMAX)
  local quot = bint_zero()
  local wordmax, nbits = BINT_WORDMAX, BINT_WORDBITS 
  
  for j=numesize-denosize,0,-1 do
    local last = math_min(denosize + j + 1, numesize)
    
    local k = denosize + j
    local n = (nume[k-1] or 0) >> shift | nume[k] << shift1 | (nume[k+1] or 0) << shift2
    
    local q = n // high
    q = q + (n % high + ((q * frac) >> BINT_WORDBITS)) // high
    repeat
      if q > 0 then
        
        local carry = q
        for i=j+1,last do
          carry = carry + nume[i] + q * (wordmax - deno[i-j])
          nume[i] = carry & wordmax
          carry = carry >> nbits
        end
        quot[j+1] = quot[j+1] + q
      end
      
      q = 1
      for i=last,j+1,-1 do
        local a, b = nume[i], deno[i-j]
        if a ~= b then
          q = a > b and 1 or 0
          break
        end
      end
    until q == 0
  end
  
  return quot, nume
end
local bint_udivmod = bint.udivmod







function bint.udiv(x, y)
  return (bint_udivmod(x, y))
end







function bint.umod(x, y)
  local _, rema = bint_udivmod(x, y)
  return rema
end
local bint_umod = bint.umod









function bint.tdivmod(x, y)
  x, y = bint_parse(x), bint_parse(y)
  local ax, ay = bint_abs(x), bint_abs(y)
  local ix, iy = tobint(ax), tobint(ay)
  local quot, rema
  if ix and iy then
    assert(not (bint_eq(x, BINT_MININTEGER) and bint_isminusone(y)), 'division overflow')
    quot, rema = bint_udivmod(ix, iy)
  else
    
    ax, ay = math_abs(bint_tonumber(x) + 0.0), math_abs(bint_tonumber(y) + 0.0)
    quot, rema = ax // ay, ax % ay
  end
  local isxneg, isyneg = bint_isneg(x), bint_isneg(y)
  if isxneg ~= isyneg then
    quot = -quot
  end
  if isxneg then
    rema = -rema
  end
  return quot, rema
end
local bint_tdivmod = bint.tdivmod







function bint.tdiv(x, y)
  return (bint_tdivmod(x, y))
end








function bint.tmod(x, y)
  local _, rema = bint_tdivmod(x, y)
  return rema
end









function bint.idivmod(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    local isnumeneg = ix[BINT_SIZE] & BINT_WORDMSB ~= 0
    local isdenoneg = iy[BINT_SIZE] & BINT_WORDMSB ~= 0
    local quot, rema = bint_udivmod(isnumeneg and -ix or ix, isdenoneg and -iy or iy)
    if isnumeneg then
      rema:_unm()
    end
    if isnumeneg ~= isdenoneg then
      quot:_unm()
      
      if not rema:iszero() then
        quot:_dec()
        rema:_add(iy)
      end
    end
    return quot, rema
  end
  local nx, ny = bint_tonumber(x), bint_tonumber(y)
  return nx // ny, nx % ny
end
local bint_idivmod = bint.idivmod








function bint.__idiv(x, y)
  local ix, iy = tobint(x), tobint(y)
  if ix and iy then
    local isnumeneg = ix[BINT_SIZE] & BINT_WORDMSB ~= 0
    local isdenoneg = iy[BINT_SIZE] & BINT_WORDMSB ~= 0
    local quot, rema = bint_udivmod(isnumeneg and -ix or ix, isdenoneg and -iy or iy)
    if isnumeneg ~= isdenoneg then
      quot:_unm()
      
      if not rema:iszero() then
        quot:_dec()
      end
    end
    return quot
  end
  return bint_tonumber(x) // bint_tonumber(y)
end






function bint.__div(x, y)
  return bint_tonumber(x) / bint_tonumber(y)
end








function bint.__mod(x, y)
  local _, rema = bint_idivmod(x, y)
  return rema
end









function bint.ipow(x, y)
  x, y = bint_new(x),  bint_new(y)
  
  local z 
  for i=getsize(y)*BINT_WORDBITS-1,0,-1 do
    z = z and z * z
    if (y[i // BINT_WORDBITS + 1] >> (i % BINT_WORDBITS)) & 1 == 1 then
      z = z and z * x or x
    end
  end
  return z or bint_one()
end









function bint.upowmod(x, y, m)
  m = bint_assert_convert(m)
  x, y = bint_new(x),  bint_new(y)
  if m:isone() then
    return bint_zero()
  end
  if bint.ult(bint_one() << (BINT_BITS // 2), m) then
    
    local wide = newmodule(BINT_BITS * 2, BINT_WORDBITS)
    local wx, wy, wm = wide.zero(), wide.zero(), wide.zero()
    for i=1,BINT_SIZE do
      wx[i], wy[i], wm[i] = x[i], y[i], m[i]
    end
    
    return setmetatable(table_move(wide.upowmod(wx, wy, wm), 1, BINT_SIZE, 1, {}), bint)
  end
  x = bint_umod(x, m)
  
  local nbits = getsize(y) * BINT_WORDBITS > 64 and BINT_WORDBITS % 4 == 0 and 4 or 1
  local mask = (1 << nbits) - 1
  local pows = {x} 
  for i=2,mask do
    pows[i] = bint_umod(pows[i-1] * x, m)
  end
  
  local z 
  for i=getsize(y)*BINT_WORDBITS-nbits,0,-nbits do
    if z then
      for _=1,nbits do
        z = bint_umod(z * z, m)
      end
    end
    local digit = (y[i // BINT_WORDBITS + 1] >> (i % BINT_WORDBITS)) & mask
    if digit ~= 0 then
      z = z and bint_umod(z * pows[digit], m) or pows[digit]
    end
  end
  return z or bint_one()
end







function bint.__pow(x, y)
  return bint_tonumber(x) ^ bint_tonumber(y)
end






function bint.__shl(x, y)
  x, y = bint_assert_convert(x), bint_assert_tointeger(y)
  if y < 0 and y > -BINT_BITS then
    return x >> -y
  end
  local z = bint_zero()
  if y >= 0 and y < BINT_BITS then
    
    local n, wordmax = y // BINT_WORDBITS, BINT_WORDMAX
    y = y % BINT_WORDBITS
    if y == 0 then 
      for i=n+1,BINT_SIZE do 
        z[i] = x[i-n]
      end
      return z
    end
    local wordbitsmy = BINT_WORDBITS - y
    local low = 0 
    for i=n+1,BINT_SIZE do
      local a = x[i-n]
      z[i] = (a << y | low) & wordmax
      low = a >> wordbitsmy
    end
  end
  return z
end






function bint.__shr(x, y)
  x, y = bint_assert_convert(x), bint_assert_tointeger(y)
  if y < 0 and y > -BINT_BITS then
    return x << -y
  end
  local z = bint_zero()
  if y >= 0 and y < BINT_BITS then
    
    local n, wordmax = y // BINT_WORDBITS, BINT_WORDMAX
    y = y % BINT_WORDBITS
    if y == 0 then 
      return table_move(x, n + 1, BINT_SIZE, 1, z)
    end
    local wordbitsmy = BINT_WORDBITS - y
    local high = 0 
    for i=BINT_SIZE,n+1,-1 do
      local a = x[i]
      z[i-n] = (a >> y | high) & wordmax
      high = a << wordbitsmy
    end
  end
  return z
end




function bint:_band(y)
  y = bint_assert_convert(y)
  for i=1,BINT_SIZE do
    self[i] = self[i] & y[i]
  end
  return self
end





function bint.__band(x, y)
  return bint_new(x):_band(y)
end




function bint:_bor(y)
  y = bint_assert_convert(y)
  for i=1,BINT_SIZE do
    self[i] = self[i] | y[i]
  end
  return self
end





function bint.__bor(x, y)
  return bint_new(x):_bor(y)
end




function bint:_bxor(y)
  y = bint_assert_convert(y)
  for i=1,BINT_SIZE do
    self[i] = self[i] ~ y[i]
  end
  return self
end





function bint.__bxor(x, y)
  return bint_new(x):_bxor(y)
end


function bint:_bnot()
  for i=1,BINT_SIZE do
    self[i] = self[i] ~ BINT_WORDMAX
  end
  return self
end



function bint.__bnot(x)
  local y = bint_zero()
  for i=1,BINT_SIZE do
    y[i] = x[i] ~ BINT_WORDMAX
  end
  return y
end


function bint:_unm()
  return self:_bnot():_inc()
end



function bint.__unm(x)
  return (~x):_inc()
end






function bint.ult(x, y)
  x, y = bint_assert_convert(x), bint_assert_convert(y)
  for i=BINT_SIZE,1,-1 do
    local a, b = x[i], y[i]
    if a ~= b then
      return a < b
    end
  end
  return false
end






function bint.ule(x, y)
  x, y = bint_assert_convert(x), bint_assert_convert(y)
  for i=BINT_SIZE,1,-1 do
    local a, b = x[i], y[i]
    if a ~= b then
      return a < b
    end
  end
  return true
end





function bint.__lt(x, y)
  local ix, iy = tobint(x) or bint_fromfloat(x), tobint(y) or bint_fromfloat(y)
  if ix and iy then
    
    local xhigh, yhigh = ix[BINT_SIZE] ~ BINT_WORDMSB, iy[BINT_SIZE] ~ BINT_WORDMSB
    if xhigh ~= yhigh then
      return xhigh < yhigh
    end
    for i=BINT_SIZE-1,1,-1 do
      local a, b = ix[i], iy[i]
      if a ~= b then
        return a < b
      end
    end
    return false
  end
  return bint_tocomparable(ix or x, y) < bint_tocomparable(iy or y, x)
end





function bint.__le(x, y)
  local ix, iy = tobint(x) or bint_fromfloat(x), tobint(y) or bint_fromfloat(y)
  if ix and iy then
    
    local xhigh, yhigh = ix[BINT_SIZE] ~ BINT_WORDMSB, iy[BINT_SIZE] ~ BINT_WORDMSB
    if xhigh ~= yhigh then
      return xhigh < yhigh
    end
    for i=BINT_SIZE-1,1,-1 do
      local a, b = ix[i], iy[i]
      if a ~= b then
        return a < b
      end
    end
    return true
  end
  return bint_tocomparable(ix or x, y) <= bint_tocomparable(iy or y, x)
end



function bint:__tostring()
  return self:tobase(10)
end






function bint.__concat(x, y)
  
  if getmetatable(x) == bint then
    x = tostring(x)
  end
  if getmetatable(y) == bint then
    y = tostring(y)
  end
  return x .. y
end


setmetatable(bint, {
  __call = function(_, x)
    return bint_new(x)
  end
})

BINT_MATHMININTEGER, BINT_MATHMAXINTEGER = bint_new(math.mininteger), bint_new(math.maxinteger)
BINT_MININTEGER = bint.mininteger()
memo[memoindex] = bint

return bint

end

return newmodule


