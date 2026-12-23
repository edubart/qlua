-- tier 2: the size check of a field access whose node offset is in the code
-- (BK_OK, ljit_s_tm.c; point t2.bk.size).  As table_ncache_size.lua, which
-- says why the layout is there on every string-hash seed: the offset learned
-- from a big table must not be used on a one-node table, behind whose array
-- lie those of others with the same key.  A region gets one try, as its first
-- miss compiles it again without the offset: hence a new function for every
-- table that a loop starts at.
local N = 64
local big = {}
for i = 1, N do big["k" .. i] = -i end
local keys = {}      -- keys[i]: the key at node i - 1
for k in pairs(big) do keys[#keys + 1] = k end
assert(#keys == N)
local bigs = {}
for j = 1, 300 do bigs[j] = big end

local wrong = 0
for i = 4, N - 1, 4 do
  local key = keys[i + 1]
  local new = load("local v = ... return {" .. key .. " = v}")
  local src = "local ts, a, b = ... local s = 0 for i = a, b do s = s + ts[i]." ..
              key .. " end return s"
  local small = {}
  for j = 1, 300 do small[j] = new(j) end
  for j = 1, 280, 9 do
    local sum = load(src)
    for _ = 1, 2 do
      if sum(bigs, j, j + 15) ~= 16 * big[key] then wrong = wrong + 1 end
    end
    if sum(small, j, j + 15) ~= 16 * j + 120 then wrong = wrong + 1 end
  end
end
print("wrong sums", wrong)

-- the same for a global of an inlined callee (tr_getglob, point t2.glob.size)
wrong = 0
for i = 4, N - 1, 4 do
  local key = keys[i + 1]
  local new = load("local v = ... return {" .. key .. " = v}")
  local src = "local _ENV; local function g () return " .. key .. " end " ..
              "return function (...) local ts, a, b = ... local s = 0 " ..
              "for i = a, b do _ENV = ts[i]; s = s + g() end return s end"
  local small = {}
  for j = 1, 300 do small[j] = new(j) end
  for j = 1, 280, 9 do
    local sum = load(src)()
    for _ = 1, 2 do
      if sum(bigs, j, j + 15) ~= 16 * big[key] then wrong = wrong + 1 end
    end
    if sum(small, j, j + 15) ~= 16 * j + 120 then wrong = wrong + 1 end
  end
end
print("wrong sums", wrong)
