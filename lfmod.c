/*
** lfmod.c
** 'fmod' for builds with a profile ('make native', see the makefile)
**
** GCC has code of its own for 'fmod' on x86, which gives another NaN than
** the C library's function when both arguments are NaNs, but it calls the
** library where a profile says that the code is cold.  This file is
** compiled without the profile, as stock Lua is; the others call it.
*/

#include <math.h>

extern double luai_fmod (double a, double b);

double luai_fmod (double a, double b) {
  return fmod(a, b);
}
