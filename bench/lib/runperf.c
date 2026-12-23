/*
** runperf: run a command, report its wall time and user-mode cycles and
** instructions (the counters of 'perf stat -e cycles:u,instructions:u',
** opened directly with perf_event_open so no perf process adds startup
** time to the measurement), and its peak memory. Used by bench/run.sh.
**
**   runperf OUT [VAR=value...] cmd [args...]
**
** stdin/stdout/stderr are inherited. Writes one line to the file OUT:
**   wall_us cycles instructions maxrss_kib
** (cycles/instructions are 'NA' if the counters cannot be opened, e.g.
** perf_event_paranoid > 2). Exits with the command's status (128+signal if
** it was killed; 127 if it could not be executed).
** On a hybrid CPU the counters are opened on the cpu_core PMU (P-cores):
** run it pinned to P-cores.
*/
#define _GNU_SOURCE
#include <errno.h>
#include <linux/perf_event.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static uint64_t pmutype (void) {  /* cpu_core PMU on hybrid CPUs, else 0 */
  FILE *f = fopen("/sys/bus/event_source/devices/cpu_core/type", "r");
  unsigned long t = 0;
  if (f == NULL) return 0;
  if (fscanf(f, "%lu", &t) != 1) t = 0;
  fclose(f);
  return (uint64_t)t;
}

static int openctr (pid_t pid, uint64_t config) {
  struct perf_event_attr a;
  memset(&a, 0, sizeof(a));
  a.size = sizeof(a);
  a.type = PERF_TYPE_HARDWARE;
  a.config = config | (pmutype() << 32);  /* PERF_PMU_TYPE_SHIFT */
  a.disabled = 1;
  a.enable_on_exec = 1;
  a.inherit = 1;
  a.exclude_kernel = 1;
  a.exclude_hv = 1;
  return (int)syscall(SYS_perf_event_open, &a, pid, -1, -1, 0);
}

static double now_us (void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1e6 + ts.tv_nsec / 1e3;
}

int main (int argc, char **argv) {
  int go[2], fc, fi, status;
  pid_t pid;
  double t0, t1;
  char c = 0;
  uint64_t cyc = 0, ins = 0;
  int okc, oki;
  struct rusage ru;
  FILE *out;
  if (argc < 3) {
    fprintf(stderr, "usage: runperf OUT [VAR=value...] cmd [args...]\n");
    return 2;
  }
  while (argc > 3 && strchr(argv[2], '=') != NULL) {
    putenv(argv[2]);
    argv[2] = argv[1];
    argv++; argc--;
  }
  if (pipe(go) != 0) { perror("runperf: pipe"); return 2; }
  t0 = now_us();
  pid = fork();
  if (pid < 0) { perror("runperf: fork"); return 2; }
  if (pid == 0) {  /* wait until the counters are attached, then exec */
    close(go[1]);
    if (read(go[0], &c, 1) != 1) _exit(127);
    close(go[0]);
    execvp(argv[2], argv + 2);
    fprintf(stderr, "runperf: cannot execute %s: %s\n", argv[2], strerror(errno));
    _exit(127);
  }
  close(go[0]);
  fc = openctr(pid, PERF_COUNT_HW_CPU_CYCLES);
  fi = openctr(pid, PERF_COUNT_HW_INSTRUCTIONS);
  if (write(go[1], &c, 1) != 1) { perror("runperf: write"); return 2; }
  close(go[1]);
  if (waitpid(pid, &status, 0) != pid) { perror("runperf: waitpid"); return 2; }
  t1 = now_us();
  okc = fc >= 0 && read(fc, &cyc, sizeof(cyc)) == (ssize_t)sizeof(cyc);
  oki = fi >= 0 && read(fi, &ins, sizeof(ins)) == (ssize_t)sizeof(ins);
  getrusage(RUSAGE_CHILDREN, &ru);
  out = fopen(argv[1], "w");
  if (out == NULL) { perror("runperf: OUT"); return 2; }
  fprintf(out, "%.0f ", t1 - t0);
  if (okc && oki) fprintf(out, "%llu %llu", (unsigned long long)cyc,
                          (unsigned long long)ins);
  else fprintf(out, "NA NA");
  fprintf(out, " %ld\n", ru.ru_maxrss);
  fclose(out);
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
  return 2;
}
