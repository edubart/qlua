class Node
  attr_reader :left, :right

  def initialize(left, right)
    @left = left
    @right = right
  end
end

def bottom_up(depth)
  return Node.new(bottom_up(depth - 1), bottom_up(depth - 1)) if depth > 0
  Node.new(nil, nil)
end

def check(node)
  return 1 if node.left.nil?
  1 + check(node.left) + check(node.right)
end

n = ARGV[0].to_i
min_depth = 4
max_depth = [min_depth + 2, n].max
puts "stretch tree of depth #{max_depth + 1}\t check: #{check(bottom_up(max_depth + 1))}"
long_lived = bottom_up(max_depth)
min_depth.step(max_depth, 2) do |depth|
  iterations = 1 << (max_depth - depth + min_depth)
  sum = 0
  iterations.times { sum += check(bottom_up(depth)) }
  puts "#{iterations}\t trees of depth #{depth}\t check: #{sum}"
end
puts "long lived tree of depth #{max_depth}\t check: #{check(long_lived)}"
