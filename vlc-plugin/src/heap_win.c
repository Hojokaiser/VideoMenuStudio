/* Memory passes between VLC and its plugins, so both must use the same C library. Which one VLC was built
 * with differs, so this looks up where libvlccore.dll gets free() from and uses that library's functions. */
#include <windows.h>
#include <string.h>

typedef void *(__cdecl *malloc_t)( size_t );
typedef void *(__cdecl *calloc_t)( size_t, size_t );
typedef void *(__cdecl *realloc_t)( void *, size_t );
typedef void  (__cdecl *free_t)( void * );

static malloc_t  p_malloc;
static calloc_t  p_calloc;
static realloc_t p_realloc;
static free_t volatile p_free;

static FARPROC FreeOf( const char *module )
{
    BYTE *base = (BYTE *)GetModuleHandleA( module );
    if( base == NULL )
        return NULL;
    const IMAGE_NT_HEADERS *nt = (const IMAGE_NT_HEADERS *)( base + ( (IMAGE_DOS_HEADER *)base )->e_lfanew );
    const IMAGE_DATA_DIRECTORY *dir = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if( dir->Size == 0 )
        return NULL;
    for( const IMAGE_IMPORT_DESCRIPTOR *d = (const void *)( base + dir->VirtualAddress ); d->Name; d++ )
    {
        if( d->OriginalFirstThunk == 0 )
            continue;
        const IMAGE_THUNK_DATA *name = (const void *)( base + d->OriginalFirstThunk );
        const IMAGE_THUNK_DATA *addr = (const void *)( base + d->FirstThunk );
        for( ; name->u1.AddressOfData; name++, addr++ )
            if( !IMAGE_SNAP_BY_ORDINAL( name->u1.Ordinal ) &&
                !lstrcmpA( (const char *)( (const IMAGE_IMPORT_BY_NAME *)( base + name->u1.AddressOfData ) )->Name, "free" ) )
                return (FARPROC)(ULONG_PTR)addr->u1.Function;
    }
    return NULL;
}

static void Resolve( void )
{
    HMODULE crt = NULL;
    FARPROC f = FreeOf( "libvlccore.dll" );
    if( f == NULL || !GetModuleHandleExA( GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                                          (LPCSTR)(ULONG_PTR)f, &crt ) || GetProcAddress( crt, "malloc" ) == NULL )
        crt = LoadLibraryA( "ucrtbase.dll" );
    p_malloc  = (malloc_t)(void *)GetProcAddress( crt, "malloc" );
    p_calloc  = (calloc_t)(void *)GetProcAddress( crt, "calloc" );
    p_realloc = (realloc_t)(void *)GetProcAddress( crt, "realloc" );
    MemoryBarrier();
    p_free    = (free_t)(void *)GetProcAddress( crt, "free" ); /* last: says that all are there */
}
#define READY() do { if( p_free == NULL ) Resolve(); } while( 0 )

void *__cdecl malloc( size_t n )           { READY(); return p_malloc( n ); }
void *__cdecl calloc( size_t a, size_t b ) { READY(); return p_calloc( a, b ); }
void *__cdecl realloc( void *p, size_t n ) { READY(); return p_realloc( p, n ); }
void  __cdecl free( void *p )              { READY(); if( p ) p_free( p ); }
char *__cdecl strdup( const char *s )
{
    const size_t n = strlen( s ) + 1;
    char *p = malloc( n );
    return p ? memcpy( p, s, n ) : NULL;
}
char *__cdecl _strdup( const char *s ) { return strdup( s ); }
#ifdef _WIN64
char *(__cdecl *__imp__strdup)( const char * ) = _strdup;
#else  /* 32-bit names get one more underscore */
char *(__cdecl *_imp___strdup)( const char * ) = _strdup;
#endif
