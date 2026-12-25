--@ other small=4
-- Event driven simulator for digital circuits. A generator writes the netlist
-- of a multiplier with accumulator (array of full adders, registers), the
-- simulator reads it, applies random operands clock by clock, and reports
-- the sums, the slowest path seen and where the gates switch most.
-- Usage: logic_simulator.lua [clock cycles]

local cycles = tonumber(arg and arg[1]) or 480
local BITS, ACC = 8, 20

--=============================== netlist writer ===============================

local Writer = {}
Writer.__index = Writer

function Writer.new()
  return setmetatable({ lines = {}, wires = 0 }, Writer)
end

function Writer:gate(kind, unit, ...)
  self.wires = self.wires + 1
  local out = "w" .. self.wires
  self.lines[#self.lines + 1] = kind .. " " .. unit .. " " .. out .. " " .. table.concat({ ... }, " ")
  return out
end

function Writer:named(kind, unit, out, ...)
  self.lines[#self.lines + 1] = table.concat({ kind, unit, out, ... }, " ")
end

function Writer:half_adder(unit, a, b)
  return self:gate("xor", unit, a, b), self:gate("and", unit, a, b)
end

function Writer:full_adder(unit, a, b, c)
  local s1, c1 = self:half_adder(unit, a, b)
  local s, c2 = self:half_adder(unit, s1, c)
  return s, self:gate("or", unit, c1, c2)
end

local function multiply_accumulate(bits, width)
  local w = Writer.new()
  w.lines[1] = "# " .. bits .. "x" .. bits .. " multiplier, " .. width .. " bit accumulator"
  local row, product = {}, {}
  for i = 0, bits - 1 do row[i] = w:gate("and", "partial", "a" .. i, "b0") end
  product[0] = row[0]
  row[bits] = nil
  for j = 1, bits - 1 do
    local carry
    local new = {}
    for i = 0, bits - 1 do
      local p = w:gate("and", "partial", "a" .. i, "b" .. j)
      local above = row[i + 1]
      if above and carry then new[i], carry = w:full_adder("array", p, above, carry)
      elseif above or carry then new[i], carry = w:half_adder("array", p, above or carry)
      else new[i] = p end
    end
    new[bits] = carry
    row = new
    product[j] = row[0]
  end
  for i = 1, bits do product[bits - 1 + i] = row[i] end
  local carry
  for i = 0, width - 1 do
    local q, p, sum = "acc" .. i, product[i], nil
    if p and carry then sum, carry = w:full_adder("adder", q, p, carry)
    elseif p or carry then sum, carry = w:half_adder("adder", q, p or carry)
    end
    local keep = w:gate("and", "register", sum, "nreset")
    w:named("dff", "register", q, keep)
  end
  w:named("not", "register", "nreset", "reset")
  return table.concat(w.lines, "\n") .. "\n"
end

--================================= simulator ==================================

local evaluate = {
  ["and"] = function(a, b) return a and b end,
  ["or"] = function(a, b) return a or b end,
  ["xor"] = function(a, b) return a ~= b end,
  ["not"] = function(a) return not a end,
}
local delay = { ["and"] = 2, ["or"] = 2, ["xor"] = 3, ["not"] = 1 }

local Circuit = {}
Circuit.__index = Circuit

function Circuit.parse(text)
  local self = setmetatable({ signals = {}, gates = {}, registers = {}, now = 0, last = 0,
    agenda = {}, events = 0, evaluations = 0 }, Circuit)
  local number = 0
  for line in text:gmatch("[^\n]+") do
    number = number + 1
    if not line:find("^%s*#") then
      local kind, unit, out, rest = line:match("^(%w+)%s+(%w+)%s+(%w+)%s+(.+)$")
      if not kind then error("line " .. number .. ": cannot read " .. line) end
      local inputs = {}
      for name in rest:gmatch("%w+") do inputs[#inputs + 1] = self:signal(name) end
      local g = { kind = kind, unit = unit, out = self:signal(out), a = inputs[1], b = inputs[2], toggles = 0 }
      if g.out.driver then error("line " .. number .. ": two gates drive " .. out) end
      g.out.driver = g
      if kind == "dff" then
        self.registers[#self.registers + 1] = g
      else
        g.eval = evaluate[kind] or error("line " .. number .. ": unknown gate " .. kind)
        g.delay = delay[kind]
        for _, s in ipairs(inputs) do s.fanout[#s.fanout + 1] = g end
        self.gates[#self.gates + 1] = g
      end
    end
  end
  return self
end

function Circuit:signal(name)
  local s = self.signals[name]
  if not s then
    s = { name = name, value = false, next = false, fanout = {} }
    self.signals[name] = s
  end
  return s
end

function Circuit:schedule(signal, value, after)
  if signal.next == value then return end
  signal.next = value
  local time = self.now + after
  local list = self.agenda[time]
  if not list then
    list = {}
    self.agenda[time] = list
  end
  list[#list + 1] = { signal = signal, value = value }
  if time > self.last then self.last = time end
end

function Circuit:touch(gate)
  self.evaluations = self.evaluations + 1
  self:schedule(gate.out, gate.eval(gate.a.value, gate.b and gate.b.value), gate.delay)
end

-- Runs until nothing changes any more; returns how long that took.
function Circuit:settle()
  local start, quiet = self.now, self.now
  while self.now <= self.last do
    local list = self.agenda[self.now]
    if list then
      self.agenda[self.now] = nil
      local touched, seen = {}, {}
      for _, e in ipairs(list) do
        local s = e.signal
        if s.value ~= e.value then
          s.value = e.value
          self.events = self.events + 1
          quiet = self.now
          if s.driver then s.driver.toggles = s.driver.toggles + 1 end
          for _, g in ipairs(s.fanout) do
            if not seen[g] then
              seen[g] = true
              touched[#touched + 1] = g
            end
          end
        end
      end
      for _, g in ipairs(touched) do self:touch(g) end
    end
    self.now = self.now + 1
  end
  return quiet - start
end

function Circuit:start()
  for _, g in ipairs(self.gates) do self:touch(g) end
  return self:settle()
end

function Circuit:clock()
  local values = {}
  for i, r in ipairs(self.registers) do values[i] = r.a.value end
  for i, r in ipairs(self.registers) do self:schedule(r.out, values[i], 1) end
end

function Circuit:set(name, bits, number)
  for i = 0, bits - 1 do
    self:schedule(self:signal(name .. i), number % 2 == 1, 1)
    number = math.floor(number / 2)
  end
end

function Circuit:get(name, bits)
  local number = 0
  for i = bits - 1, 0, -1 do
    number = number * 2 + (self:signal(name .. i).value and 1 or 0)
  end
  return number
end

--================================= test bench =================================

local state = 4711
local function random(limit)
  state = state * 69621 % 2147483647
  return state % limit
end

local netlist = multiply_accumulate(BITS, ACC)
local c = Circuit.parse(netlist)
c:start()
c:set("reset", 1, 0)
c:schedule(c:signal("reset"), true, 1)
c:settle()
c:clock()
c:settle()
c:schedule(c:signal("reset"), false, 1)

local expected, trace, slowest, slow_at, total_time = 0, 0, 0, 0, 0
for i = 1, cycles do
  local a, b = random(2 ^ BITS), random(2 ^ BITS)
  c:set("a", BITS, a)
  c:set("b", BITS, b)
  local t = c:settle()
  total_time = total_time + t
  if t > slowest then slowest, slow_at = t, i end
  c:clock()
  c:settle()
  expected = (expected + a * b) % 2 ^ ACC
  local got = c:get("acc", ACC)
  if got ~= expected then
    error(string.format("cycle %d: %d x %d gives %d instead of %d", i, a, b, got, expected))
  end
  trace = (trace * 31 + got) % 1000003
end

local units = {}
for _, g in ipairs(c.gates) do
  local u = units[g.unit]
  if not u then
    u = { name = g.unit, gates = 0, toggles = 0, busiest = g }
    units[g.unit] = u
    units[#units + 1] = u
  end
  u.gates, u.toggles = u.gates + 1, u.toggles + g.toggles
  if g.toggles > u.busiest.toggles then u.busiest = g end
end
table.sort(units, function(x, y) return x.name < y.name end)

print(string.format("%d gates, %d registers, %d cycles, last sum %d, trace %d", #c.gates, #c.registers,
  cycles, expected, trace))
print(string.format("%d events, %d evaluations, settles in %.3f on average, at most %d (cycle %d)",
  c.events, c.evaluations, total_time / cycles, slowest, slow_at))
for _, u in ipairs(units) do
  print(string.format("  %-9s %4d gates %7d toggles, busiest %s with %d", u.name, u.gates, u.toggles,
    u.busiest.out.name, u.busiest.toggles))
end
