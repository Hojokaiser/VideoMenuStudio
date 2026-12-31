// Lets programs that are built on a new Linux run on an old one, from 2012 on. The C library keeps every function as it was, under its
// old version number; these ask for that one. Without this the program would need the newest version, which only a new Linux has.
// start.c does the same for the start of a program. FFmpeg is built with both files too.
#define _GNU_SOURCE
#include <link.h>
#include <stdarg.h>
#define OLD(result, name, types, names) \
	result old_##name types; \
	__asm__(".symver old_" #name "," #name "@GLIBC_2.2.5"); \
	result name types {return old_##name names;}

typedef unsigned long word;
OLD(int, pthread_create, (void *a, const void *b, void *(*c)(void *), void *d), (a, b, c, d))
OLD(int, pthread_detach, (word a), (a))
OLD(int, pthread_attr_setstacksize, (void *a, word b), (a, b))
OLD(void *, dlopen, (const char *a, int b), (a, b))
OLD(void *, dlsym, (void *a, const char *b), (a, b))
OLD(double, pow, (double a, double b), (a, b))
OLD(int, pthread_join, (word a, void **b), (a, b))
OLD(int, pthread_once, (void *a, void (*b)(void)), (a, b))
OLD(int, glob64, (const char *a, int b, int (*c)(const char *, int), void *d), (a, b, c, d))
OLD(float, powf, (float a, float b), (a, b))
OLD(double, hypot, (double a, double b), (a, b))
OLD(float, hypotf, (float a, float b), (a, b))
OLD(float, atan2f, (float a, float b), (a, b))
OLD(double, exp, (double a), (a))
OLD(double, exp2, (double a), (a))
OLD(double, log, (double a), (a))
OLD(double, log2, (double a), (a))
OLD(double, sinh, (double a), (a))
OLD(double, cosh, (double a), (a))
OLD(float, expf, (float a), (a))
OLD(float, exp2f, (float a), (a))
OLD(float, logf, (float a), (a))
OLD(float, log2f, (float a), (a))
OLD(float, log10f, (float a), (a))
OLD(float, acosf, (float a), (a))

// These had another name.
int __xstat64(int, const char *, void *), __lxstat64(int, const char *, void *), __fxstat64(int, int, void *);
int stat64(const char *a, void *b) {return __xstat64(1, a, b);}
int lstat64(const char *a, void *b) {return __lxstat64(1, a, b);}
int fstat64(int a, void *b) {return __fxstat64(1, a, b);}
int old_fcntl(int, int, ...);
__asm__(".symver old_fcntl,fcntl@GLIBC_2.2.5");
int fcntl64(int a, int b, word c) {return old_fcntl(a, b, c);}
char __libc_single_threaded = 0;

int old_pthread_setname_np(word a, const char *b);
__asm__(".symver old_pthread_setname_np,pthread_setname_np@GLIBC_2.12");
int pthread_setname_np(word a, const char *b) {return old_pthread_setname_np(a, b);}

// These two have no old version that behaves the same.
float sqrtf(float x) {__asm__("sqrtss %0, %0" : "+x"(x)); return x;}
double fmod(double x, double y) {
	long double a = x, b = y;
	unsigned short s;
	do __asm__ volatile("fprem\n\tfnstsw %1" : "+t"(a), "=a"(s) : "u"(b) : "cc"); while (s & 0x400);
	return a;
}
long before(const char *s, char **end, int base) __asm__("strtol");
long __isoc23_strtol(const char *s, char **end, int base) {return before(s, end, base);}
unsigned long ubefore(const char *s, char **end, int base) __asm__("strtoul");
unsigned long __isoc23_strtoul(const char *s, char **end, int base) {return ubefore(s, end, base);}
int __isoc99_vsscanf(const char *, const char *, va_list);
int __isoc23_sscanf(const char *s, const char *f, ...) {
	va_list a;
	va_start(a, f);
	int n = __isoc99_vsscanf(s, f, a);
	va_end(a);
	return n;
}

// C++ asks this which library a piece of code is in, to find its error handling. Older systems only have the slower way.
struct place {unsigned long long flags; void *start, *end, *map, *frames; unsigned long long more[7];};
struct search {word at; struct place *to;};
static int look(struct dl_phdr_info *lib, size_t size, void *data) {
	struct search *s = data;
	const ElfW(Phdr) *frames = 0, *hit = 0;
	for (int i = 0; i < lib->dlpi_phnum; i++) {
		const ElfW(Phdr) *h = &lib->dlpi_phdr[i];
		if (h->p_type == PT_GNU_EH_FRAME) frames = h;
		if (h->p_type == PT_LOAD && s->at - (lib->dlpi_addr + h->p_vaddr) < h->p_memsz) hit = h;
	}
	if (!hit || !frames) return 0;
	*s->to = (struct place){0, (void *)(lib->dlpi_addr + hit->p_vaddr), (void *)(lib->dlpi_addr + hit->p_vaddr + hit->p_memsz), 0,
		(void *)(lib->dlpi_addr + frames->p_vaddr)};
	return 1;
}
int own_find(void *at, struct place *to) __asm__("_dl_find_object");
int own_find(void *at, struct place *to) {
	struct search s = {(word)at, to};
	return dl_iterate_phdr(look, &s) ? 0 : -1;
}
