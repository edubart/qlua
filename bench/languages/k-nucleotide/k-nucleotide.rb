def count_all(seq, k)
  counts = Hash.new(0)
  (seq.size - k + 1).times { |i| counts[seq[i, k]] += 1 }
  counts
end

def write_frequencies(seq, k)
  entries = count_all(seq, k).to_a
  entries.sort_by! { |key, count| [-count, key] }
  entries.each do |key, count|
    puts format("%s %.3f", key, count * 100.0 / (seq.size - k + 1))
  end
  puts
end

def write_count(seq, fragment)
  counts = count_all(seq, fragment.size)
  puts "#{counts[fragment]}\t#{fragment}"
end

def read_sequence
  while (line = $stdin.gets)
    break if line.start_with?(">THREE")
  end
  lines = []
  while (line = $stdin.gets)
    break if line.start_with?(">")
    lines << line.chomp
  end
  lines.join.upcase
end

seq = read_sequence
write_frequencies(seq, 1)
write_frequencies(seq, 2)
%w[GGT GGTA GGTATT GGTATTTTAATT GGTATTTTAATTTATAGT].each do |fragment|
  write_count(seq, fragment)
end
