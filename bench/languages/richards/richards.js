// The names follow the JavaScript version of Octane, without its bit sets.
const ID_IDLE = 0, ID_WORKER = 1, ID_HANDLER_A = 2, ID_HANDLER_B = 3, ID_DEVICE_A = 4, ID_DEVICE_B = 5;
const KIND_DEVICE = 0, KIND_WORK = 1;
const DATA_SIZE = 4;
const COUNT = 10000;

class Packet {
  constructor(link, id, kind) {
    this.link = link;
    this.id = id;
    this.kind = kind;
    this.a1 = 0;
    this.a2 = [];
    for (let i = 0; i < DATA_SIZE; i++) this.a2.push(0);
  }

  addTo(queue) {
    this.link = null;
    if (queue === null) return this;
    let last = queue;
    while (last.link !== null) last = last.link;
    last.link = this;
    return queue;
  }
}

class Task {
  constructor(link, id, priority, queue, work) {
    this.link = link;
    this.id = id;
    this.priority = priority;
    this.queue = queue;
    this.work = work;
    this.pending = queue !== null;
    this.waiting = true;
    this.holding = false;
  }

  isHeldOrSuspended() {
    return this.holding || (!this.pending && this.waiting);
  }

  takePacket() {
    const packet = this.queue;
    this.queue = packet.link;
    this.waiting = false;
    this.pending = this.queue !== null;
    return packet;
  }

  run() {
    let packet = null;
    if (this.pending && this.waiting && !this.holding) packet = this.takePacket();
    return this.work.run(packet);
  }

  checkPriorityAdd(task, packet) {
    if (this.queue === null) {
      this.queue = packet;
      this.pending = true;
      if (this.priority > task.priority) return this;
    } else {
      this.queue = packet.addTo(this.queue);
    }
    return task;
  }
}

class IdleWork {
  constructor(scheduler, v1, count) {
    this.scheduler = scheduler;
    this.v1 = v1;
    this.count = count;
  }

  run(packet) {
    this.count--;
    if (this.count === 0) return this.scheduler.holdCurrent();
    if (this.v1 % 2 === 0) {
      this.v1 = this.v1 >> 1;
      return this.scheduler.release(ID_DEVICE_A);
    }
    this.v1 = (this.v1 >> 1) ^ 0xD008;
    return this.scheduler.release(ID_DEVICE_B);
  }
}

class DeviceWork {
  constructor(scheduler) {
    this.scheduler = scheduler;
    this.held = null;
  }

  run(packet) {
    if (packet === null) {
      if (this.held === null) return this.scheduler.suspendCurrent();
      const held = this.held;
      this.held = null;
      return this.scheduler.queue(held);
    }
    this.held = packet;
    return this.scheduler.holdCurrent();
  }
}

class WorkerWork {
  constructor(scheduler, handler, letter) {
    this.scheduler = scheduler;
    this.handler = handler;
    this.letter = letter;
  }

  run(packet) {
    if (packet === null) return this.scheduler.suspendCurrent();
    if (this.handler === ID_HANDLER_A) {
      this.handler = ID_HANDLER_B;
    } else {
      this.handler = ID_HANDLER_A;
    }
    packet.id = this.handler;
    packet.a1 = 0;
    for (let i = 0; i < DATA_SIZE; i++) {
      this.letter++;
      if (this.letter > 26) this.letter = 1;
      packet.a2[i] = this.letter;
    }
    return this.scheduler.queue(packet);
  }
}

class HandlerWork {
  constructor(scheduler) {
    this.scheduler = scheduler;
    this.works = null;
    this.devices = null;
  }

  run(packet) {
    if (packet !== null) {
      if (packet.kind === KIND_WORK) {
        this.works = packet.addTo(this.works);
      } else {
        this.devices = packet.addTo(this.devices);
      }
    }
    const work = this.works;
    if (work !== null) {
      const count = work.a1;
      if (count < DATA_SIZE) {
        const device = this.devices;
        if (device !== null) {
          this.devices = device.link;
          device.a1 = work.a2[count];
          work.a1 = count + 1;
          return this.scheduler.queue(device);
        }
      } else {
        this.works = work.link;
        return this.scheduler.queue(work);
      }
    }
    return this.scheduler.suspendCurrent();
  }
}

class Scheduler {
  constructor() {
    this.queueCount = 0;
    this.holdCount = 0;
    this.blocks = [null, null, null, null, null, null];
    this.list = null;
    this.current = null;
    this.currentId = null;
  }

  addTask(id, priority, queue, work) {
    this.list = new Task(this.list, id, priority, queue, work);
    this.blocks[id] = this.list;
  }

  schedule() {
    this.current = this.list;
    while (this.current !== null) {
      if (this.current.isHeldOrSuspended()) {
        this.current = this.current.link;
      } else {
        this.currentId = this.current.id;
        this.current = this.current.run();
      }
    }
  }

  release(id) {
    const task = this.blocks[id];
    if (task === null) return task;
    task.holding = false;
    if (task.priority > this.current.priority) return task;
    return this.current;
  }

  holdCurrent() {
    this.holdCount++;
    this.current.holding = true;
    return this.current.link;
  }

  suspendCurrent() {
    this.current.waiting = true;
    return this.current;
  }

  queue(packet) {
    const task = this.blocks[packet.id];
    if (task === null) return task;
    this.queueCount++;
    packet.link = null;
    packet.id = this.currentId;
    return task.checkPriorityAdd(this.current, packet);
  }
}

function richards() {
  const scheduler = new Scheduler();
  scheduler.addTask(ID_IDLE, 0, null, new IdleWork(scheduler, 1, COUNT));
  scheduler.list.waiting = false;

  let queue = new Packet(null, ID_WORKER, KIND_WORK);
  queue = new Packet(queue, ID_WORKER, KIND_WORK);
  scheduler.addTask(ID_WORKER, 1000, queue, new WorkerWork(scheduler, ID_HANDLER_A, 0));

  queue = new Packet(null, ID_DEVICE_A, KIND_DEVICE);
  queue = new Packet(queue, ID_DEVICE_A, KIND_DEVICE);
  queue = new Packet(queue, ID_DEVICE_A, KIND_DEVICE);
  scheduler.addTask(ID_HANDLER_A, 2000, queue, new HandlerWork(scheduler));

  queue = new Packet(null, ID_DEVICE_B, KIND_DEVICE);
  queue = new Packet(queue, ID_DEVICE_B, KIND_DEVICE);
  queue = new Packet(queue, ID_DEVICE_B, KIND_DEVICE);
  scheduler.addTask(ID_HANDLER_B, 3000, queue, new HandlerWork(scheduler));

  scheduler.addTask(ID_DEVICE_A, 4000, null, new DeviceWork(scheduler));
  scheduler.addTask(ID_DEVICE_B, 5000, null, new DeviceWork(scheduler));
  scheduler.schedule();
  return [scheduler.queueCount, scheduler.holdCount];
}

const n = Number(process.argv[2]);
let queued = 0, held = 0;
for (let i = 0; i < n; i++) {
  const [q, h] = richards();
  queued += q;
  held += h;
}
console.log(`${queued} ${held}`);
