/* The C++ library asks for a function that only newer Linux systems have; the older one does the same job here. */
extern unsigned long strtoul( const char *, char **, int );
__attribute__((visibility("hidden"))) unsigned long __isoc23_strtoul( const char *s, char **e, int base )
{
    return strtoul( s, e, base );
}

/* Debian and Ubuntu build VLC with another marker in the names of a plugin's entry points ("t64").
 * The plugin offers both, so that one file works in every VLC 3.0. */
typedef int (*vlc_set_cb)( void *, void *, int, ... );
extern int vlc_entry__3_0_0f( vlc_set_cb, void * );
extern const char *vlc_entry_copyright__3_0_0f( void );
extern const char *vlc_entry_license__3_0_0f( void );
#define SHOW __attribute__((visibility("default")))
SHOW int vlc_entry__3_0_0ft64( vlc_set_cb set, void *opaque ) { return vlc_entry__3_0_0f( set, opaque ); }
SHOW const char *vlc_entry_copyright__3_0_0ft64( void ) { return vlc_entry_copyright__3_0_0f(); }
SHOW const char *vlc_entry_license__3_0_0ft64( void ) { return vlc_entry_license__3_0_0f(); }
