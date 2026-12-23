--@ numeric small=1
-- A small feed-forward neural network trained by stochastic gradient descent
-- with momentum, on a three-armed spiral classification problem.

local exp = math.exp

local function tanh(x)
  if x > 20 then return 1 elseif x < -20 then return -1 end
  local a, b = exp(x), exp(-x)
  return (a - b) / (a + b)
end

local activations = {
  tanh = { apply = tanh, slope = function(y) return 1 - y * y end },
  relu = {
    apply = function(x) return x > 0 and x or 0 end,
    slope = function(y) return y > 0 and 1 or 0 end,
  },
  linear = { apply = function(x) return x end, slope = function() return 1 end },
}

local seed = 20011
local function random()
  seed = seed * 16807 % 2147483647
  return seed / 2147483647
end

-- Fully connected layer; weights[i] are the inputs of unit i, bias last
local Layer = {}
Layer.__index = Layer

function Layer.new(inputs, units, activation)
  local layer = {
    inputs = inputs, units = units, activation = activations[activation],
    weights = {}, momentum = {}, output = {}, delta = {},
  }
  local scale = math.sqrt(6 / (inputs + units))
  for i = 1, units do
    local w, m = {}, {}
    for j = 1, inputs + 1 do
      w[j] = (2 * random() - 1) * scale
      m[j] = 0
    end
    layer.weights[i], layer.momentum[i] = w, m
  end
  return setmetatable(layer, Layer)
end

function Layer:forward(input)
  self.input = input
  local apply, output = self.activation.apply, self.output
  for i = 1, self.units do
    local w = self.weights[i]
    local sum = w[self.inputs + 1]
    for j = 1, self.inputs do sum = sum + w[j] * input[j] end
    output[i] = apply(sum)
  end
  return output
end

-- Takes dE/d(output); returns dE/d(input) for the layer below
function Layer:backward(errors)
  local slope, below = self.activation.slope, {}
  for j = 1, self.inputs do below[j] = 0 end
  for i = 1, self.units do
    local delta = errors[i] * slope(self.output[i])
    self.delta[i] = delta
    for j, weight in ipairs(self.weights[i]) do
      if j <= self.inputs then below[j] = below[j] + delta * weight end
    end
  end
  return below
end

function Layer:update(rate, inertia)
  local input, bias = self.input, self.inputs + 1
  for i = 1, self.units do
    local w, m = self.weights[i], self.momentum[i]
    local step = rate * self.delta[i]
    for j = 1, self.inputs do
      m[j] = inertia * m[j] - step * input[j]
      w[j] = w[j] + m[j]
    end
    m[bias] = inertia * m[bias] - step
    w[bias] = w[bias] + m[bias]
  end
end

local Network = {}
Network.__index = Network

function Network.new(sizes, hidden)
  local layers = {}
  for i = 2, #sizes do
    layers[i - 1] = Layer.new(sizes[i - 1], sizes[i], i < #sizes and hidden or "linear")
  end
  return setmetatable({ layers = layers }, Network)
end

local function softmax(scores)
  local top, sum, out = math.max(scores[1], scores[2], scores[3]), 0, {}
  for i, s in ipairs(scores) do
    out[i] = exp(s - top)
    sum = sum + out[i]
  end
  for i = 1, #out do out[i] = out[i] / sum end
  return out
end

function Network:predict(input)
  for _, layer in ipairs(self.layers) do input = layer:forward(input) end
  return softmax(input)
end

-- One training step with the cross-entropy loss; returns the loss
function Network:train(input, class, rate)
  local errors = self:predict(input)
  local loss = -math.log(errors[class])
  errors[class] = errors[class] - 1
  for i = #self.layers, 1, -1 do errors = self.layers[i]:backward(errors) end
  for _, layer in ipairs(self.layers) do layer:update(rate, 0.8) end
  return loss
end

-- Three interleaved spiral arms
local function makeSamples(perClass)
  local samples = {}
  for class = 1, 3 do
    for i = 1, perClass do
      local r = i / perClass
      local angle = class * 2 * math.pi / 3 + r * 3 + (random() - 0.5) * 0.3
      samples[#samples + 1] = { class = class, input = { r * math.cos(angle), r * math.sin(angle) } }
    end
  end
  return samples
end

local function shuffle(list)
  for i = #list, 2, -1 do
    local j = math.floor(random() * i) + 1
    list[i], list[j] = list[j], list[i]
  end
end

local function accuracy(net, samples)
  local right = 0
  for _, sample in ipairs(samples) do
    local p = net:predict(sample.input)
    local best = 1
    for i = 2, #p do if p[i] > p[best] then best = i end end
    if best == sample.class then right = right + 1 end
  end
  return right / #samples
end

local N = tonumber(arg and arg[1]) or 60
local training, testing = makeSamples(100), makeSamples(40)
local out = {}
for _, hidden in ipairs { "tanh", "relu" } do
  local net, loss = Network.new({ 2, 16, 12, 3 }, hidden), nil
  for epoch = 1, N do
    shuffle(training)
    loss = 0
    for _, sample in ipairs(training) do
      loss = loss + net:train(sample.input, sample.class, 0.02 / (1 + epoch / 50))
    end
  end
  out[#out + 1] = string.format("%s loss=%.5f train=%.4f test=%.4f", hidden,
    loss / #training, accuracy(net, training), accuracy(net, testing))
end
print("neuralnet " .. table.concat(out, " "))
