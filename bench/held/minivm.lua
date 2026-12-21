-- A small stack-based virtual machine: an assembler turns a textual program
-- with labels into an array of numbers, and two interpreters run it, one
-- dispatching with an if-chain on the opcode and one through a table of
-- handler functions. The program counts primes by trial division (calling a
-- subroutine per candidate) and computes a Fibonacci number recursively.
-- Stresses: interpreter loops, array reads, branch chains, calls through
-- tables, small table allocation per call frame.

local N = tonumber(arg and arg[1]) or 3

---------------------------------------------------------------- opcodes

local OPS = {
  "PUSH", "LOAD", "STORE", "ADD", "SUB", "MUL", "MOD", "LT", "EQ",
  "JMP", "JZ", "JNZ", "CALL", "RET", "POP", "DUP", "HALT",
}
local OPERANDS = { PUSH = 1, LOAD = 1, STORE = 1, JMP = 1, JZ = 1, JNZ = 1, CALL = 2 }
local OPCODE = {}
for i, name in ipairs(OPS) do
  OPCODE[name] = i
end

local PUSH, LOAD, STORE, ADD, SUB, MUL, MOD, LT, EQ =
  OPCODE.PUSH, OPCODE.LOAD, OPCODE.STORE, OPCODE.ADD, OPCODE.SUB,
  OPCODE.MUL, OPCODE.MOD, OPCODE.LT, OPCODE.EQ
local JMP, JZ, JNZ, CALL, RET, POP, DUP, HALT =
  OPCODE.JMP, OPCODE.JZ, OPCODE.JNZ, OPCODE.CALL, OPCODE.RET,
  OPCODE.POP, OPCODE.DUP, OPCODE.HALT

---------------------------------------------------------------- assembler

-- Two passes: the first records label addresses, the second emits code.
local function assemble(source)
  local lines = {}
  for raw in source:gmatch("[^\n]+") do
    local line = raw:gsub(";.*", ""):match("^%s*(.-)%s*$")
    if line ~= "" then
      lines[#lines + 1] = line
    end
  end

  local labels, pc = {}, 1
  for _, line in ipairs(lines) do
    local label = line:match("^([%w_]+):$")
    if label then
      labels[label] = pc
    else
      local op = line:match("^(%u+)")
      if not OPCODE[op] then
        error("unknown instruction: " .. line)
      end
      pc = pc + 1 + (OPERANDS[op] or 0)
    end
  end

  local code = {}
  for _, line in ipairs(lines) do
    if not line:match(":$") then
      local words = {}
      for w in line:gmatch("%S+") do
        words[#words + 1] = w
      end
      code[#code + 1] = OPCODE[words[1]]
      for i = 2, #words do
        local w = words[i]
        local value = tonumber(w) or labels[w]
        if not value then
          error("undefined label: " .. w)
        end
        code[#code + 1] = value
      end
    end
  end
  return code
end

---------------------------------------------------------------- interpreters

-- Interpreter 1: one loop, if-chain dispatch, locals in a table per frame.
local function run_switch(code, max_stack)
  local stack, sp = {}, 0
  local locals = {}
  local frames, fp = {}, 0
  local pc = 1
  local steps = 0
  while true do
    local op = code[pc]
    steps = steps + 1
    if op == LOAD then
      sp = sp + 1
      stack[sp] = locals[code[pc + 1]]
      pc = pc + 2
    elseif op == PUSH then
      sp = sp + 1
      stack[sp] = code[pc + 1]
      pc = pc + 2
    elseif op == STORE then
      locals[code[pc + 1]] = stack[sp]
      sp = sp - 1
      pc = pc + 2
    elseif op == ADD then
      sp = sp - 1
      stack[sp] = stack[sp] + stack[sp + 1]
      pc = pc + 1
    elseif op == SUB then
      sp = sp - 1
      stack[sp] = stack[sp] - stack[sp + 1]
      pc = pc + 1
    elseif op == MUL then
      sp = sp - 1
      stack[sp] = stack[sp] * stack[sp + 1]
      pc = pc + 1
    elseif op == MOD then
      sp = sp - 1
      stack[sp] = stack[sp] % stack[sp + 1]
      pc = pc + 1
    elseif op == LT then
      sp = sp - 1
      stack[sp] = (stack[sp] < stack[sp + 1]) and 1 or 0
      pc = pc + 1
    elseif op == EQ then
      sp = sp - 1
      stack[sp] = (stack[sp] == stack[sp + 1]) and 1 or 0
      pc = pc + 1
    elseif op == JMP then
      pc = code[pc + 1]
    elseif op == JZ then
      local v = stack[sp]
      sp = sp - 1
      if v == 0 then pc = code[pc + 1] else pc = pc + 2 end
    elseif op == JNZ then
      local v = stack[sp]
      sp = sp - 1
      if v ~= 0 then pc = code[pc + 1] else pc = pc + 2 end
    elseif op == CALL then
      local nargs = code[pc + 2]
      fp = fp + 1
      frames[fp] = { ret = pc + 3, locals = locals }
      locals = {}
      for i = nargs - 1, 0, -1 do
        locals[i] = stack[sp]
        sp = sp - 1
      end
      pc = code[pc + 1]
    elseif op == RET then
      local frame = frames[fp]
      frames[fp] = nil
      fp = fp - 1
      locals = frame.locals
      pc = frame.ret
    elseif op == POP then
      sp = sp - 1
      pc = pc + 1
    elseif op == DUP then
      sp = sp + 1
      stack[sp] = stack[sp - 1]
      pc = pc + 1
    elseif op == HALT then
      return stack[sp], steps
    else
      error("bad opcode " .. tostring(op) .. " at " .. pc)
    end
    if sp > max_stack then
      error("stack overflow")
    end
  end
end

-- Interpreter 2: a VM object and one handler function per opcode.
local VM = {}
VM.__index = VM

function VM.new(code)
  return setmetatable({
    code = code, stack = {}, sp = 0, pc = 1,
    locals = {}, frames = {}, fp = 0, halted = false,
  }, VM)
end

function VM:push(v)
  self.sp = self.sp + 1
  self.stack[self.sp] = v
end

function VM:pop()
  local v = self.stack[self.sp]
  self.sp = self.sp - 1
  return v
end

function VM:operand(i)
  return self.code[self.pc + i]
end

local function binary(f)
  return function(vm)
    local b = vm:pop()
    local a = vm:pop()
    vm:push(f(a, b))
    vm.pc = vm.pc + 1
  end
end

local handlers = {
  [PUSH] = function(vm) vm:push(vm:operand(1)); vm.pc = vm.pc + 2 end,
  [LOAD] = function(vm) vm:push(vm.locals[vm:operand(1)]); vm.pc = vm.pc + 2 end,
  [STORE] = function(vm) vm.locals[vm:operand(1)] = vm:pop(); vm.pc = vm.pc + 2 end,
  [ADD] = binary(function(a, b) return a + b end),
  [SUB] = binary(function(a, b) return a - b end),
  [MUL] = binary(function(a, b) return a * b end),
  [MOD] = binary(function(a, b) return a % b end),
  [LT] = binary(function(a, b) return a < b and 1 or 0 end),
  [EQ] = binary(function(a, b) return a == b and 1 or 0 end),
  [JMP] = function(vm) vm.pc = vm:operand(1) end,
  [JZ] = function(vm)
    if vm:pop() == 0 then vm.pc = vm:operand(1) else vm.pc = vm.pc + 2 end
  end,
  [JNZ] = function(vm)
    if vm:pop() ~= 0 then vm.pc = vm:operand(1) else vm.pc = vm.pc + 2 end
  end,
  [CALL] = function(vm)
    local nargs = vm:operand(2)
    vm.fp = vm.fp + 1
    vm.frames[vm.fp] = { ret = vm.pc + 3, locals = vm.locals }
    local locals = {}
    for i = nargs - 1, 0, -1 do
      locals[i] = vm:pop()
    end
    vm.locals = locals
    vm.pc = vm:operand(1)
  end,
  [RET] = function(vm)
    local frame = vm.frames[vm.fp]
    vm.frames[vm.fp] = nil
    vm.fp = vm.fp - 1
    vm.locals = frame.locals
    vm.pc = frame.ret
  end,
  [POP] = function(vm) vm:pop(); vm.pc = vm.pc + 1 end,
  [DUP] = function(vm) vm:push(vm.stack[vm.sp]); vm.pc = vm.pc + 1 end,
  [HALT] = function(vm) vm.halted = true end,
}

function VM:run()
  local code = self.code
  local steps = 0
  while not self.halted do
    local handler = handlers[code[self.pc]]
    if not handler then
      error("bad opcode at " .. self.pc)
    end
    handler(self)
    steps = steps + 1
  end
  return self.stack[self.sp], steps
end

---------------------------------------------------------------- the program

local function program(limit, fib_n)
  return ([[
; main: count the primes below LIMIT, then compute fib(FIBN)
        PUSH 0
        STORE 0          ; count
        PUSH 2
        STORE 1          ; n
loop:
        LOAD 1
        PUSH LIMIT
        LT
        JZ done
        LOAD 1
        CALL is_prime 1
        LOAD 0
        ADD
        STORE 0
        LOAD 1
        PUSH 1
        ADD
        STORE 1
        JMP loop
done:
        LOAD 0
        PUSH 100000
        MUL
        PUSH FIBN
        CALL fib 1
        ADD
        HALT

; is_prime(n): 1 if n is prime, else 0 (n >= 2)
is_prime:
        PUSH 2
        STORE 1          ; d
ploop:
        LOAD 0
        LOAD 1
        DUP
        MUL
        LT               ; n < d*d ?
        JNZ prime
        LOAD 0
        LOAD 1
        MOD
        JZ composite
        LOAD 1
        PUSH 1
        ADD
        STORE 1
        JMP ploop
prime:
        PUSH 1
        RET
composite:
        PUSH 0
        RET

; fib(n), recursively
fib:
        LOAD 0
        PUSH 2
        LT
        JZ fib_rec
        LOAD 0
        RET
fib_rec:
        LOAD 0
        PUSH 1
        SUB
        CALL fib 1
        LOAD 0
        PUSH 2
        SUB
        CALL fib 1
        ADD
        RET
]]):gsub("LIMIT", tostring(limit)):gsub("FIBN", tostring(fib_n))
end

---------------------------------------------------------------- main

local function count_primes(limit)
  local composite, count = {}, 0
  for i = 2, limit - 1 do
    if not composite[i] then
      count = count + 1
      for j = i * i, limit - 1, i do
        composite[j] = true
      end
    end
  end
  return count
end

local function fib(n)
  if n < 2 then return n end
  return fib(n - 1) + fib(n - 2)
end

local LIMIT, FIBN = 6000, 16
local expected = count_primes(LIMIT) * 100000 + fib(FIBN)

local checksum = 0
for round = 1, N do
  local code = assemble(program(LIMIT, FIBN))
  local r1, steps1 = run_switch(code, 1000)
  local r2, steps2 = VM.new(code):run()
  if r1 ~= expected or r2 ~= expected or steps1 ~= steps2 then
    error(string.format("wrong result: %d %d, expected %d", r1, r2, expected))
  end
  checksum = checksum + r1 + steps1 * round
end

print(string.format("minivm %d", checksum))
