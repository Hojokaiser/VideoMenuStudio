// Only for programs, not for libraries; see compat.c.
// An old C library expects the program to bring the function that runs its own preparations; a new one accepts that.
typedef unsigned long word;
typedef void step(int, char **, char **);
extern step *__preinit_array_start[] __attribute__((visibility("hidden"))), *__preinit_array_end[] __attribute__((visibility("hidden")));
extern step *__init_array_start[] __attribute__((visibility("hidden"))), *__init_array_end[] __attribute__((visibility("hidden")));
extern void (*__fini_array_start[])(void) __attribute__((visibility("hidden"))), (*__fini_array_end[])(void) __attribute__((visibility("hidden")));
static void first(int n, char **args, char **env) {
	for (step **f = __preinit_array_start; f < __preinit_array_end; f++) (*f)(n, args, env);
	for (step **f = __init_array_start; f < __init_array_end; f++) (*f)(n, args, env);
}
static void last(void) {
	for (word n = __fini_array_end - __fini_array_start; n--;) __fini_array_start[n]();
}
int old_start(int (*)(int, char **, char **), int, char **, step *, void (*)(void), void (*)(void), void *);
__asm__(".symver old_start,__libc_start_main@GLIBC_2.2.5");
int __libc_start_main(int (*run)(int, char **, char **), int n, char **args, step *a, void (*b)(void), void (*c)(void), void *stack) {
	return old_start(run, n, args, first, last, c, stack);
}
