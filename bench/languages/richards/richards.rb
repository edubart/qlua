# The names follow the JavaScript version of Octane, without its bit sets.
ID_IDLE, ID_WORKER, ID_HANDLER_A, ID_HANDLER_B, ID_DEVICE_A, ID_DEVICE_B = 0, 1, 2, 3, 4, 5
KIND_DEVICE, KIND_WORK = 0, 1
DATA_SIZE = 4
COUNT = 10000

class Packet
  attr_accessor :link, :id, :kind, :a1, :a2

  def initialize(link, id, kind)
    @link = link
    @id = id
    @kind = kind
    @a1 = 0
    @a2 = Array.new(DATA_SIZE, 0)
  end

  def add_to(queue)
    @link = nil
    return self if queue.nil?
    last = queue
    last = last.link until last.link.nil?
    last.link = self
    queue
  end
end

class Task
  attr_accessor :link, :id, :priority, :waiting, :holding

  def initialize(link, id, priority, queue, work)
    @link = link
    @id = id
    @priority = priority
    @queue = queue
    @work = work
    @pending = !queue.nil?
    @waiting = true
    @holding = false
  end

  def held_or_suspended?
    @holding || (!@pending && @waiting)
  end

  def take_packet
    packet = @queue
    @queue = packet.link
    @waiting = false
    @pending = !@queue.nil?
    packet
  end

  def run
    packet = nil
    packet = take_packet if @pending && @waiting && !@holding
    @work.run(packet)
  end

  def check_priority_add(task, packet)
    if @queue.nil?
      @queue = packet
      @pending = true
      return self if @priority > task.priority
    else
      @queue = packet.add_to(@queue)
    end
    task
  end
end

class IdleWork
  def initialize(scheduler, v1, count)
    @scheduler = scheduler
    @v1 = v1
    @count = count
  end

  def run(packet)
    @count -= 1
    return @scheduler.hold_current if @count == 0
    if @v1 % 2 == 0
      @v1 = @v1 >> 1
      return @scheduler.release(ID_DEVICE_A)
    end
    @v1 = (@v1 >> 1) ^ 0xD008
    @scheduler.release(ID_DEVICE_B)
  end
end

class DeviceWork
  def initialize(scheduler)
    @scheduler = scheduler
    @held = nil
  end

  def run(packet)
    if packet.nil?
      return @scheduler.suspend_current if @held.nil?
      held = @held
      @held = nil
      return @scheduler.queue(held)
    end
    @held = packet
    @scheduler.hold_current
  end
end

class WorkerWork
  def initialize(scheduler, handler, letter)
    @scheduler = scheduler
    @handler = handler
    @letter = letter
  end

  def run(packet)
    return @scheduler.suspend_current if packet.nil?
    if @handler == ID_HANDLER_A
      @handler = ID_HANDLER_B
    else
      @handler = ID_HANDLER_A
    end
    packet.id = @handler
    packet.a1 = 0
    DATA_SIZE.times do |i|
      @letter += 1
      @letter = 1 if @letter > 26
      packet.a2[i] = @letter
    end
    @scheduler.queue(packet)
  end
end

class HandlerWork
  def initialize(scheduler)
    @scheduler = scheduler
    @works = nil
    @devices = nil
  end

  def run(packet)
    unless packet.nil?
      if packet.kind == KIND_WORK
        @works = packet.add_to(@works)
      else
        @devices = packet.add_to(@devices)
      end
    end
    work = @works
    unless work.nil?
      count = work.a1
      if count < DATA_SIZE
        device = @devices
        unless device.nil?
          @devices = device.link
          device.a1 = work.a2[count]
          work.a1 = count + 1
          return @scheduler.queue(device)
        end
      else
        @works = work.link
        return @scheduler.queue(work)
      end
    end
    @scheduler.suspend_current
  end
end

class Scheduler
  attr_reader :queue_count, :hold_count, :list

  def initialize
    @queue_count = 0
    @hold_count = 0
    @blocks = Array.new(6)
    @list = nil
    @current = nil
    @current_id = nil
  end

  def add_task(id, priority, queue, work)
    @list = Task.new(@list, id, priority, queue, work)
    @blocks[id] = @list
  end

  def schedule
    @current = @list
    until @current.nil?
      if @current.held_or_suspended?
        @current = @current.link
      else
        @current_id = @current.id
        @current = @current.run
      end
    end
  end

  def release(id)
    task = @blocks[id]
    return task if task.nil?
    task.holding = false
    return task if task.priority > @current.priority
    @current
  end

  def hold_current
    @hold_count += 1
    @current.holding = true
    @current.link
  end

  def suspend_current
    @current.waiting = true
    @current
  end

  def queue(packet)
    task = @blocks[packet.id]
    return task if task.nil?
    @queue_count += 1
    packet.link = nil
    packet.id = @current_id
    task.check_priority_add(@current, packet)
  end
end

def richards
  scheduler = Scheduler.new
  scheduler.add_task(ID_IDLE, 0, nil, IdleWork.new(scheduler, 1, COUNT))
  scheduler.list.waiting = false

  queue = Packet.new(nil, ID_WORKER, KIND_WORK)
  queue = Packet.new(queue, ID_WORKER, KIND_WORK)
  scheduler.add_task(ID_WORKER, 1000, queue, WorkerWork.new(scheduler, ID_HANDLER_A, 0))

  queue = Packet.new(nil, ID_DEVICE_A, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_A, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_A, KIND_DEVICE)
  scheduler.add_task(ID_HANDLER_A, 2000, queue, HandlerWork.new(scheduler))

  queue = Packet.new(nil, ID_DEVICE_B, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_B, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_B, KIND_DEVICE)
  scheduler.add_task(ID_HANDLER_B, 3000, queue, HandlerWork.new(scheduler))

  scheduler.add_task(ID_DEVICE_A, 4000, nil, DeviceWork.new(scheduler))
  scheduler.add_task(ID_DEVICE_B, 5000, nil, DeviceWork.new(scheduler))
  scheduler.schedule
  return scheduler.queue_count, scheduler.hold_count
end

queued = held = 0
ARGV[0].to_i.times do
  q, h = richards
  queued += q
  held += h
end
puts "#{queued} #{held}"
