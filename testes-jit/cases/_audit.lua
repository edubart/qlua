-- every operator x edge operands, each combination in a fresh closure so
-- tier 2 specializes on its types; also constant operands (K/I forms)
local vals = {"0", "1", "-1", "2", "3", "-3", "7", "63", "64", "65", "-63", "-64", "-65",
  "math.maxinteger", "math.mininteger", "(math.maxinteger - 1)",
  "0.0", "-0.0", "0.5", "-2.5", "1.5", "3.0", "-3.0", "(1/0)", "(-1/0)", "(0/0)", "(-(0/0))",
  "2^53", "(2^53 + 1)", "-2^53", "2^63", "-2^63", "1e308", "5e-324", "(2^53 - 1)", "2^52"}
local function run(src, ...)
  local f = assert(load(src))
  local out = {}
  for rep = 1, 4 do
    local ok, r, c = pcall(f, ...)
    if not ok then r = tostring(r):gsub("^[^:]*:%d+: ", "") end
    -- the sign of a NaN result is unspecified (C, IEEE: operand order)
    local function S(v) v = tostring(v) return (v:gsub("%-nan", "nan")) end
    out[#out + 1] = tostring(ok) .. " " .. S(r) .. " " .. tostring(math.type(r)) .. " " .. S(c)
  end
  return table.concat(out, "|")
end

local M = {}
function M.arith (ops)
  for _, op in ipairs(ops) do
    for _, a in ipairs(vals) do
      for _, b in ipairs(vals) do
        local av, bv = load("return " .. a)(), load("return " .. b)()
        -- register x register
        local s1 = "local x, y = ... local r for i = 1, 6 do r = x " .. op .. " y end return r"
        -- register x constant (K / I forms)
        local s2 = "local x = ... local r for i = 1, 6 do r = x " .. op .. " " .. b .. " end return r"
        local s3 = "local y = ... local r for i = 1, 6 do r = " .. a .. " " .. op .. " y end return r"
        -- accumulating (loop-carried value)
        local s4 = "local x, y = ... local r = x for i = 1, 3 do r = r " .. op .. " y end return r"
        print(op, a, b, run(s1, av, bv), run(s2, av), run(s3, bv), run(s4, av, bv))
      end
    end
  end
end
function M.compare (cmps)
  for _, op in ipairs(cmps) do
    for _, a in ipairs(vals) do
      for _, b in ipairs(vals) do
        local av, bv = load("return " .. a)(), load("return " .. b)()
        local s1 = "local x, y = ... local c, d = 0, 0 for i = 1, 6 do if x " .. op .. " y then c = c + 1 end if not (x " .. op .. " y) then d = d + 1 end end return c, d"
        local s2 = "local x = ... local c, d = 0, 0 for i = 1, 6 do if x " .. op .. " " .. b .. " then c = c + 1 end if not (x " .. op .. " " .. b .. ") then d = d + 1 end end return c, d"
        local s3 = "local y = ... local c, d = 0, 0 for i = 1, 6 do if " .. a .. " " .. op .. " y then c = c + 1 end if not (" .. a .. " " .. op .. " y) then d = d + 1 end end return c, d"
        local s4 = "local x, y = ... local c, d = 0, 0.0 for i = 1, 6 do local z = x + 0.0 if z " .. op .. " y + 0.0 then c = c + 1 end d = d + z end return c, d"
        print(op, a, b, run(s1, av, bv), run(s2, av), run(s3, bv), run(s4, av, bv))
      end
    end
  end
end
function M.unary ()
  for _, a in ipairs(vals) do
    local av = load("return " .. a)()
    for _, src in ipairs{
      "local x = ... local r for i = 1, 5 do r = -x end return r",
      "local x = ... local r for i = 1, 5 do r = ~x end return r",
      "local x = ... local r for i = 1, 5 do r = not x end return r",
      "local x = ... local r for i = 1, 5 do r = math.sqrt(x) end return r",
      "local x = ... local r for i = 1, 5 do r = math.abs(x) end return r",
      "local x = ... local r for i = 1, 5 do r = math.floor(x) end return r",
      "local x = ... local r for i = 1, 5 do r = math.ceil(x) end return r",
      "local x = ... local r = 0 for i = 1, 5 do r = r + math.floor(x * 0.5) end return r",
      "local x = ... local r = 0 for i = 1, 5 do r = r + math.abs(x - i) end return r",
      "local x = ... local r = 0.0 for i = 1, 5 do r = r + math.sqrt(x + i) end return r",
      "local x = ... local r for i = 1, 5 do r = x // 1 end return r",
      "local x = ... local r for i = 1, 5 do r = x % -1 end return r",
      "local x = ... local r for i = 1, 5 do r = x % 0.0 end return r",
      "local x = ... local r for i = 1, 5 do r = x // 0.0 end return r",
      "local x = ... local r for i = 1, 5 do r = x // -1 end return r",
      "local x = ... local r for i = 1, 5 do r = x % math.mininteger end return r",
      "local x = ... local r for i = 1, 5 do r = math.mininteger // x end return r",
      "local x = ... local r for i = 1, 5 do r = math.mininteger % x end return r",
    } do print(a, src:sub(30, 60), run(src, av)) end
  end
end
return M
