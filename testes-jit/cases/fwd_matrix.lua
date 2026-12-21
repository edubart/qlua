-- result forwarding (ljit.c fwdselect): every arithmetic producer x every
-- consumer class (arithmetic in each operand position, K/I forms, the
-- forwarded value used twice, LT/LE either side, LTI/LEI/GTI/GEI) over
-- ints, floats, mixed, wraparound, inf/nan/-0.0, min/maxinteger, division
-- by zero, string coercion, metamethods and wrong types (error messages
-- name the variables).  The pair functions are straight-line (tier 1);
-- each runs over all operand tuples twice, so any threshold compiles it.
local mi, ma = math.mininteger, math.maxinteger
local mt = {}
for _, e in ipairs{"add", "sub", "mul", "div"} do
  mt["__" .. e] = function (a, b)
    return "mm" .. e .. "(" .. (type(a) == "table" and "T" or tostring(a))
           .. "," .. (type(b) == "table" and "T" or tostring(b)) .. ")"
  end
end
mt.__lt = function (a, b) return type(a) == "table" end
mt.__le = function (a, b) return type(b) == "table" end
local T = setmetatable({}, mt)

local VX = { 3, -7, ma, mi, 2.5, -0.0, 1/0, 0/0, "10", T }
local VY = { 2, -1, 0, 0.5, ma, "3" }
local VO = { 5, -5, 2.5, -0.0, 1/0, 0/0, "4", mi, T, nil, false }
local NO = 11  -- #VO with the nil

local PROD = {  -- (binary?, expression of x and y)
  { true, "x + y" }, { true, "x - y" }, { true, "x * y" }, { true, "x / y" },
  { false, "x + 2" }, { false, "x - 9" }, { false, "x + 2.5" },
  { false, "x - 0.5" }, { false, "x * 3" }, { false, "x * 0.25" },
  { false, "x / 4" }, { false, "x / 0" },
}
local CONS = {
  "t + o", "o + t", "t - o", "o - t", "t * o", "o * t", "t / o", "o / t",
  "t + t", "t - t", "t * t", "t / t",
  "t + 1", "t - 1", "t + 0.5", "t - 0.75", "t * 3", "t * 1.5", "t / 2",
  "t / 0.5", "t + 7", "t * 0",
  "t < o", "o < t", "t <= o", "o <= t", "t > o", "t >= o",
  "t < 5", "t <= 5", "t > 5", "t >= 5", "t < 2.5", "t > -1",
}

local function show (v)
  if type(v) == "table" then return "T" end
  if type(v) == "number" then return math.type(v) .. ":" .. tostring(v) end
  return tostring(v)
end

for _, pr in ipairs(PROD) do
  for _, c in ipairs(CONS) do
    local cmp = c:find("[<>]")
    local body = cmp and ("if " .. c .. " then return 'T', t end\n  return 'F', t")
                      or ("local u = " .. c .. "\n  return u, t")
    local src = "local x, y, o = ...\n" ..
                "return function (x, y, o)\n  local t = " .. pr[2] .. "\n  " ..
                body .. "\nend"
    local f = assert(load(src, "=fw(" .. pr[2] .. "|" .. c .. ")"))()
    for round = 1, 2 do
      local out = {}
      for ix = 1, #VX do
        for iy = 1, (pr[1] and #VY or 1) do
          for io = 1, NO do
            local ok, r, t = pcall(f, VX[ix], VY[iy], VO[io])
            out[#out + 1] = ok and (show(r) .. "/" .. show(t)) or ("E:" .. tostring(r))
          end
        end
      end
      print(pr[2] .. " | " .. c .. " #" .. round, table.concat(out, " "))
    end
  end
end
