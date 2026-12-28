#ifndef MKVMENU_CONFIG_H
#define MKVMENU_CONFIG_H
#define PACKAGE "vlc"
#define PACKAGE_NAME "vlc"
#define VERSION "3.0.24"
#define PACKAGE_VERSION "3.0.24"
#define N_(s) (s)
#define _(s) vlc_gettext(s)
#define HAVE_ZLIB 1
#define VLC_MODULE_COPYRIGHT "Copyright the VideoLAN authors"
#define VLC_MODULE_LICENSE VLC_LICENSE_LGPL_2_1_PLUS
#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif
#ifdef __cplusplus
# define restrict __restrict__
#endif
#define HAVE_ATTRIBUTE_PACKED 1
/* plain strtol() and friends, so that the plugin also loads on systems with an older C library */
#ifndef _WIN32
# include <features.h>
# undef __GLIBC_USE_C2X_STRTOL
# define __GLIBC_USE_C2X_STRTOL 0
# undef __GLIBC_USE_C23_STRTOL
# define __GLIBC_USE_C23_STRTOL 0
#else
/* what VLC's own compatibility library adds on Windows */
# define _POSIX_THREAD_SAFE_FUNCTIONS 200112L
# define WIN32_LEAN_AND_MEAN 1
# include <winsock2.h>
# include <string.h>
# include <time.h>
# define poll(fds, n, ms) WSAPoll(fds, n, ms)
static inline char *vms_strcasestr( const char *a, const char *b )
{
    const size_t n = strlen( b );
    for( ; *a; a++ )
        if( !_strnicmp( a, b, n ) )
            return (char *)a;
    return n ? NULL : (char *)a;
}
# define strcasestr vms_strcasestr
#endif
#endif
