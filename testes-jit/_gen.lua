-- What the generators (fuzzgen*.lua) share:
--   local seed, R, pick, w, finish, chance, percent = dofile ".../_gen.lua"
-- Their first argument is the seed.  'w' adds a line to the program, and
-- 'finish' prints it.  Rules for generators: README.md.
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local out = {}
return seed, R,
  function (t) return t[R(#t)] end,              -- pick: one of a list
  function (s) out[#out + 1] = s end,            -- w
  function () print(table.concat(out, "\n")) end,  -- finish
  function (n) return R(n) == 1 end,             -- chance: once in n times
  function (p) return R(100) <= p end            -- percent: p of 100 times
