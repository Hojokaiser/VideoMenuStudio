/* The C++ library asks for a function that only newer Linux systems have; the older one does the same job here. */
extern unsigned long strtoul( const char *, char **, int );
__attribute__((visibility("hidden"))) unsigned long __isoc23_strtoul( const char *s, char **e, int base )
{
    return strtoul( s, e, base );
}
