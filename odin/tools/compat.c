// Three C library functions whose newest versions exist only on very new Linux systems (glibc 2.38 and 2.43).
float sqrtf(float x) {__asm__("sqrtss %0, %0" : "+x"(x)); return x;}
double fmod(double x, double y) {
	long double a = x, b = y;
	unsigned short s;
	do __asm__ volatile("fprem\n\tfnstsw %1" : "+t"(a), "=a"(s) : "u"(b) : "cc"); while (s & 0x400);
	return a;
}
long before(const char *s, char **end, int base) __asm__("strtol");
long __isoc23_strtol(const char *s, char **end, int base) {return before(s, end, base);}
