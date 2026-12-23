/*
** $Id: ljit_os.h $
** Copy-and-patch JIT: what ljit.c needs from the operating system
** See Copyright Notice in lua.h
**
** (the 'lua' executable's allocator, rpmalloc/, has its own part for each)
**
**   JIT_OS_RW, JIT_OS_RX: protections of memory
**   jit_os_pagesize()  unit of protection: 4, 16 or 64 KB
**   jit_os_map(at, n)  'n' bytes of new memory, RW, at 'at' or, if it is
**     NULL, anywhere; NULL if there is no room
**   JIT_OS_COMMITS  is that only a range of addresses, whose pages get memory
**     by 'jit_os_protect'? (Windows counts them before they are used)
**   jit_os_unmap(p, n)  give back what 'jit_os_map' returned
**   jit_os_protect(p, n, prot)  change whole pages; 0 if refused
*/

#ifndef ljit_os_h
#define ljit_os_h

#include <stddef.h>

#include <unistd.h>  /* getpid */


#if defined(_WIN32)	/* { Windows */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#define JIT_OS_RW	PAGE_READWRITE
#define JIT_OS_RX	PAGE_EXECUTE_READ

#define jit_os_pagesize()	((size_t)4096)
#define jit_os_unmap(p,n)	((void)(n), (void)VirtualFree(p, 0, MEM_RELEASE))
#define jit_os_map(at,n)	VirtualAlloc(at, n, MEM_RESERVE, PAGE_NOACCESS)
#define JIT_OS_COMMITS	1

static int jit_os_protect (void *p, size_t n, int prot) {
  DWORD old;
  return VirtualAlloc(p, n, MEM_COMMIT, (DWORD)prot) != NULL &&
         VirtualProtect(p, n, (DWORD)prot, &old) != 0;
}

#else				/* }{ POSIX */

/*
** macOS (UNTESTED): pages are never writable and executable at once, which
** Apple's arm64 requires.  Without the hardened runtime that is enough; with
** it, MAP_JIT memory (whose protection changes per thread) is not used, so
** 'mprotect' is refused and the JIT stays off, unless the program has the
** entitlement com.apple.security.cs.allow-unsigned-executable-memory.
*/
#include <sys/mman.h>

#if !defined(MAP_FIXED_NOREPLACE)  /* the address is a hint then */
#define MAP_FIXED_NOREPLACE	0
#endif

#define JIT_OS_RW	(PROT_READ | PROT_WRITE)
#define JIT_OS_RX	(PROT_READ | PROT_EXEC)

#define jit_os_pagesize()	((size_t)sysconf(_SC_PAGESIZE))
#define jit_os_unmap(p,n)	((void)munmap(p, n))
#define jit_os_protect(p,n,prot)	(mprotect(p, n, prot) == 0)
#define JIT_OS_COMMITS	0

static void *jit_os_map (void *at, size_t n) {
  int flags = MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE;
  void *p = mmap(at, n, JIT_OS_RW,
                 at != NULL ? flags | MAP_FIXED_NOREPLACE : flags, -1, 0);
  if (p == MAP_FAILED) return NULL;
  if (at == NULL || p == at) return p;
  munmap(p, n);  /* flag ignored */
  return NULL;
}

#endif				/* } */

#endif
