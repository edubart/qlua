/* The names follow the JavaScript version of Octane, without its bit sets. */
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

enum { ID_IDLE, ID_WORKER, ID_HANDLER_A, ID_HANDLER_B, ID_DEVICE_A, ID_DEVICE_B, TASKS };
enum { KIND_DEVICE, KIND_WORK };
#define DATA_SIZE 4
#define COUNT 10000

typedef struct Packet {
  struct Packet *link;
  int id, kind, a1;
  int a2[DATA_SIZE];
} Packet;

typedef struct Task Task;
typedef struct Scheduler Scheduler;

/* A method that is found at run time is a pointer to a function. */
typedef struct Work {
  Task *(*run)(struct Work *self, Packet *packet);
  Scheduler *scheduler;
  union {
    struct { int v1, count; } idle;
    struct { Packet *held; } device;
    struct { int handler, letter; } worker;
    struct { Packet *works, *devices; } handler;
  } u;
} Work;

struct Task {
  Task *link;
  int id, priority;
  Packet *queue;
  Work *work;
  bool pending, waiting, holding;
};

struct Scheduler {
  int queueCount, holdCount;
  Task *blocks[TASKS];
  Task *list, *current;
  int currentId;
};

static Packet *newPacket(Packet *link, int id, int kind) {
  Packet *packet = malloc(sizeof(Packet));
  packet->link = link;
  packet->id = id;
  packet->kind = kind;
  packet->a1 = 0;
  for (int i = 0; i < DATA_SIZE; i++) packet->a2[i] = 0;
  return packet;
}

static Packet *addTo(Packet *packet, Packet *queue) {
  packet->link = NULL;
  if (queue == NULL) return packet;
  Packet *last = queue;
  while (last->link != NULL) last = last->link;
  last->link = packet;
  return queue;
}

static Task *newTask(Task *link, int id, int priority, Packet *queue, Work *work) {
  Task *task = malloc(sizeof(Task));
  task->link = link;
  task->id = id;
  task->priority = priority;
  task->queue = queue;
  task->work = work;
  task->pending = queue != NULL;
  task->waiting = true;
  task->holding = false;
  return task;
}

static bool isHeldOrSuspended(const Task *task) {
  return task->holding || (!task->pending && task->waiting);
}

static Packet *takePacket(Task *task) {
  Packet *packet = task->queue;
  task->queue = packet->link;
  task->waiting = false;
  task->pending = task->queue != NULL;
  return packet;
}

static Task *run(Task *task) {
  Packet *packet = NULL;
  if (task->pending && task->waiting && !task->holding) packet = takePacket(task);
  return task->work->run(task->work, packet);
}

static Task *checkPriorityAdd(Task *self, Task *task, Packet *packet) {
  if (self->queue == NULL) {
    self->queue = packet;
    self->pending = true;
    if (self->priority > task->priority) return self;
  } else {
    self->queue = addTo(packet, self->queue);
  }
  return task;
}

static void addTask(Scheduler *s, int id, int priority, Packet *queue, Work *work) {
  s->list = newTask(s->list, id, priority, queue, work);
  s->blocks[id] = s->list;
}

static void schedule(Scheduler *s) {
  s->current = s->list;
  while (s->current != NULL) {
    if (isHeldOrSuspended(s->current)) {
      s->current = s->current->link;
    } else {
      s->currentId = s->current->id;
      s->current = run(s->current);
    }
  }
}

static Task *releaseTask(Scheduler *s, int id) {
  Task *task = s->blocks[id];
  if (task == NULL) return task;
  task->holding = false;
  if (task->priority > s->current->priority) return task;
  return s->current;
}

static Task *holdCurrent(Scheduler *s) {
  s->holdCount++;
  s->current->holding = true;
  return s->current->link;
}

static Task *suspendCurrent(Scheduler *s) {
  s->current->waiting = true;
  return s->current;
}

static Task *queuePacket(Scheduler *s, Packet *packet) {
  Task *task = s->blocks[packet->id];
  if (task == NULL) return task;
  s->queueCount++;
  packet->link = NULL;
  packet->id = s->currentId;
  return checkPriorityAdd(task, s->current, packet);
}

static Task *runIdle(Work *self, Packet *packet) {
  (void)packet;
  self->u.idle.count--;
  if (self->u.idle.count == 0) return holdCurrent(self->scheduler);
  if (self->u.idle.v1 % 2 == 0) {
    self->u.idle.v1 = self->u.idle.v1 >> 1;
    return releaseTask(self->scheduler, ID_DEVICE_A);
  }
  self->u.idle.v1 = (self->u.idle.v1 >> 1) ^ 0xD008;
  return releaseTask(self->scheduler, ID_DEVICE_B);
}

static Task *runDevice(Work *self, Packet *packet) {
  if (packet == NULL) {
    if (self->u.device.held == NULL) return suspendCurrent(self->scheduler);
    Packet *held = self->u.device.held;
    self->u.device.held = NULL;
    return queuePacket(self->scheduler, held);
  }
  self->u.device.held = packet;
  return holdCurrent(self->scheduler);
}

static Task *runWorker(Work *self, Packet *packet) {
  if (packet == NULL) return suspendCurrent(self->scheduler);
  if (self->u.worker.handler == ID_HANDLER_A) self->u.worker.handler = ID_HANDLER_B;
  else self->u.worker.handler = ID_HANDLER_A;
  packet->id = self->u.worker.handler;
  packet->a1 = 0;
  for (int i = 0; i < DATA_SIZE; i++) {
    self->u.worker.letter++;
    if (self->u.worker.letter > 26) self->u.worker.letter = 1;
    packet->a2[i] = self->u.worker.letter;
  }
  return queuePacket(self->scheduler, packet);
}

static Task *runHandler(Work *self, Packet *packet) {
  if (packet != NULL) {
    if (packet->kind == KIND_WORK) self->u.handler.works = addTo(packet, self->u.handler.works);
    else self->u.handler.devices = addTo(packet, self->u.handler.devices);
  }
  Packet *work = self->u.handler.works;
  if (work != NULL) {
    int count = work->a1;
    if (count < DATA_SIZE) {
      Packet *device = self->u.handler.devices;
      if (device != NULL) {
        self->u.handler.devices = device->link;
        device->a1 = work->a2[count];
        work->a1 = count + 1;
        return queuePacket(self->scheduler, device);
      }
    } else {
      self->u.handler.works = work->link;
      return queuePacket(self->scheduler, work);
    }
  }
  return suspendCurrent(self->scheduler);
}

static Work *newWork(Scheduler *s, Task *(*runWork)(Work *, Packet *)) {
  Work *work = calloc(1, sizeof(Work));
  work->run = runWork;
  work->scheduler = s;
  return work;
}

static void richards(int *queued, int *held) {
  Scheduler *s = calloc(1, sizeof(Scheduler));
  Packet *packets[8];
  Work *work = newWork(s, runIdle);
  work->u.idle.v1 = 1;
  work->u.idle.count = COUNT;
  addTask(s, ID_IDLE, 0, NULL, work);
  s->list->waiting = false;

  packets[0] = newPacket(NULL, ID_WORKER, KIND_WORK);
  packets[1] = newPacket(packets[0], ID_WORKER, KIND_WORK);
  work = newWork(s, runWorker);
  work->u.worker.handler = ID_HANDLER_A;
  addTask(s, ID_WORKER, 1000, packets[1], work);

  packets[2] = newPacket(NULL, ID_DEVICE_A, KIND_DEVICE);
  packets[3] = newPacket(packets[2], ID_DEVICE_A, KIND_DEVICE);
  packets[4] = newPacket(packets[3], ID_DEVICE_A, KIND_DEVICE);
  addTask(s, ID_HANDLER_A, 2000, packets[4], newWork(s, runHandler));

  packets[5] = newPacket(NULL, ID_DEVICE_B, KIND_DEVICE);
  packets[6] = newPacket(packets[5], ID_DEVICE_B, KIND_DEVICE);
  packets[7] = newPacket(packets[6], ID_DEVICE_B, KIND_DEVICE);
  addTask(s, ID_HANDLER_B, 3000, packets[7], newWork(s, runHandler));

  addTask(s, ID_DEVICE_A, 4000, NULL, newWork(s, runDevice));
  addTask(s, ID_DEVICE_B, 5000, NULL, newWork(s, runDevice));
  schedule(s);
  *queued += s->queueCount;
  *held += s->holdCount;

  for (int i = 0; i < 8; i++) free(packets[i]);
  for (int i = 0; i < TASKS; i++) {
    free(s->blocks[i]->work);
    free(s->blocks[i]);
  }
  free(s);
}

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  int queued = 0, held = 0;
  for (int i = 0; i < n; i++) richards(&queued, &held);
  printf("%d %d\n", queued, held);
  return 0;
}
