# The names follow the JavaScript version of Octane, without its bit sets.
import sys

ID_IDLE, ID_WORKER, ID_HANDLER_A, ID_HANDLER_B, ID_DEVICE_A, ID_DEVICE_B = range(6)
KIND_DEVICE, KIND_WORK = range(2)
DATA_SIZE = 4
COUNT = 10000


class Packet:
    def __init__(self, link, id, kind):
        self.link = link
        self.id = id
        self.kind = kind
        self.a1 = 0
        self.a2 = [0] * DATA_SIZE

    def add_to(self, queue):
        self.link = None
        if queue is None:
            return self
        last = queue
        while last.link is not None:
            last = last.link
        last.link = self
        return queue


class Task:
    def __init__(self, link, id, priority, queue, work):
        self.link = link
        self.id = id
        self.priority = priority
        self.queue = queue
        self.work = work
        self.pending = queue is not None
        self.waiting = True
        self.holding = False

    def is_held_or_suspended(self):
        return self.holding or (not self.pending and self.waiting)

    def take_packet(self):
        packet = self.queue
        self.queue = packet.link
        self.waiting = False
        self.pending = self.queue is not None
        return packet

    def run(self):
        packet = None
        if self.pending and self.waiting and not self.holding:
            packet = self.take_packet()
        return self.work.run(packet)

    def check_priority_add(self, task, packet):
        if self.queue is None:
            self.queue = packet
            self.pending = True
            if self.priority > task.priority:
                return self
        else:
            self.queue = packet.add_to(self.queue)
        return task


class IdleWork:
    def __init__(self, scheduler, v1, count):
        self.scheduler = scheduler
        self.v1 = v1
        self.count = count

    def run(self, packet):
        self.count -= 1
        if self.count == 0:
            return self.scheduler.hold_current()
        if self.v1 % 2 == 0:
            self.v1 = self.v1 >> 1
            return self.scheduler.release(ID_DEVICE_A)
        self.v1 = (self.v1 >> 1) ^ 0xD008
        return self.scheduler.release(ID_DEVICE_B)


class DeviceWork:
    def __init__(self, scheduler):
        self.scheduler = scheduler
        self.held = None

    def run(self, packet):
        if packet is None:
            if self.held is None:
                return self.scheduler.suspend_current()
            held = self.held
            self.held = None
            return self.scheduler.queue(held)
        self.held = packet
        return self.scheduler.hold_current()


class WorkerWork:
    def __init__(self, scheduler, handler, letter):
        self.scheduler = scheduler
        self.handler = handler
        self.letter = letter

    def run(self, packet):
        if packet is None:
            return self.scheduler.suspend_current()
        if self.handler == ID_HANDLER_A:
            self.handler = ID_HANDLER_B
        else:
            self.handler = ID_HANDLER_A
        packet.id = self.handler
        packet.a1 = 0
        for i in range(DATA_SIZE):
            self.letter += 1
            if self.letter > 26:
                self.letter = 1
            packet.a2[i] = self.letter
        return self.scheduler.queue(packet)


class HandlerWork:
    def __init__(self, scheduler):
        self.scheduler = scheduler
        self.works = None
        self.devices = None

    def run(self, packet):
        if packet is not None:
            if packet.kind == KIND_WORK:
                self.works = packet.add_to(self.works)
            else:
                self.devices = packet.add_to(self.devices)
        work = self.works
        if work is not None:
            count = work.a1
            if count < DATA_SIZE:
                device = self.devices
                if device is not None:
                    self.devices = device.link
                    device.a1 = work.a2[count]
                    work.a1 = count + 1
                    return self.scheduler.queue(device)
            else:
                self.works = work.link
                return self.scheduler.queue(work)
        return self.scheduler.suspend_current()


class Scheduler:
    def __init__(self):
        self.queue_count = 0
        self.hold_count = 0
        self.blocks = [None] * 6
        self.list = None
        self.current = None
        self.current_id = None

    def add_task(self, id, priority, queue, work):
        self.list = Task(self.list, id, priority, queue, work)
        self.blocks[id] = self.list

    def schedule(self):
        self.current = self.list
        while self.current is not None:
            if self.current.is_held_or_suspended():
                self.current = self.current.link
            else:
                self.current_id = self.current.id
                self.current = self.current.run()

    def release(self, id):
        task = self.blocks[id]
        if task is None:
            return task
        task.holding = False
        if task.priority > self.current.priority:
            return task
        return self.current

    def hold_current(self):
        self.hold_count += 1
        self.current.holding = True
        return self.current.link

    def suspend_current(self):
        self.current.waiting = True
        return self.current

    def queue(self, packet):
        task = self.blocks[packet.id]
        if task is None:
            return task
        self.queue_count += 1
        packet.link = None
        packet.id = self.current_id
        return task.check_priority_add(self.current, packet)


def richards():
    scheduler = Scheduler()
    scheduler.add_task(ID_IDLE, 0, None, IdleWork(scheduler, 1, COUNT))
    scheduler.list.waiting = False

    queue = Packet(None, ID_WORKER, KIND_WORK)
    queue = Packet(queue, ID_WORKER, KIND_WORK)
    scheduler.add_task(ID_WORKER, 1000, queue, WorkerWork(scheduler, ID_HANDLER_A, 0))

    queue = Packet(None, ID_DEVICE_A, KIND_DEVICE)
    queue = Packet(queue, ID_DEVICE_A, KIND_DEVICE)
    queue = Packet(queue, ID_DEVICE_A, KIND_DEVICE)
    scheduler.add_task(ID_HANDLER_A, 2000, queue, HandlerWork(scheduler))

    queue = Packet(None, ID_DEVICE_B, KIND_DEVICE)
    queue = Packet(queue, ID_DEVICE_B, KIND_DEVICE)
    queue = Packet(queue, ID_DEVICE_B, KIND_DEVICE)
    scheduler.add_task(ID_HANDLER_B, 3000, queue, HandlerWork(scheduler))

    scheduler.add_task(ID_DEVICE_A, 4000, None, DeviceWork(scheduler))
    scheduler.add_task(ID_DEVICE_B, 5000, None, DeviceWork(scheduler))
    scheduler.schedule()
    return scheduler.queue_count, scheduler.hold_count


def main():
    queued = held = 0
    for _ in range(int(sys.argv[1])):
        q, h = richards()
        queued += q
        held += h
    print("%d %d" % (queued, held))


main()
