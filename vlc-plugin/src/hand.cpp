/* VLC only knows an arrow and no pointer at all. The plugin therefore gives the video window under the mouse
 * a hand itself. It only touches windows that belong to this VLC. */
#include "hand.h"

#ifdef _WIN32
#include <windows.h>
#include <vector>

struct hand_c::sys_t
{
    std::vector<HWND> windows;
    HCURSOR hand  = LoadCursor( NULL, IDC_HAND );
    HCURSOR arrow = LoadCursor( NULL, IDC_ARROW );
};

/* the two windows VLC draws a video in: "VLC video main ..." and "VLC video output ..." */
static bool IsVideo( HWND w )
{
    DWORD pid = 0;
    char  name[64];
    GetWindowThreadProcessId( w, &pid );
    return pid == GetCurrentProcessId() && GetClassNameA( w, name, sizeof( name ) ) > 0 &&
           !_strnicmp( name, "VLC ", 4 );
}

static void Set( HWND w, HCURSOR from, HCURSOR to )
{
    /* leave it alone while VLC hides the pointer */
    if( (HCURSOR)GetClassLongPtr( w, GCLP_HCURSOR ) == from )
        SetClassLongPtr( w, GCLP_HCURSOR, (LONG_PTR)to );
}

void hand_c::Show( pointer_t pointer )
{
    /* VLC shows its arrow here again whenever the mouse moves, so only the hand needs help */
    const bool b_hand = pointer == HAND;
    if( !p_sys )
    {
        if( !b_hand )
            return;
        p_sys = new sys_t;
    }
    if( !b_hand && p_sys->windows.empty() )
        return;

    POINT p;
    if( b_hand )
    {
        if( !GetCursorPos( &p ) )
            return;
        for( HWND w = WindowFromPoint( p ); w; w = GetAncestor( w, GA_PARENT ) )
            if( IsVideo( w ) )
            {
                bool b_known = false;
                for( HWND k : p_sys->windows )
                    b_known |= k == w;
                if( !b_known )
                    p_sys->windows.push_back( w );
                Set( w, p_sys->arrow, p_sys->hand );
            }
    }
    else
    {
        for( HWND w : p_sys->windows )
            if( IsWindow( w ) )
                Set( w, p_sys->hand, p_sys->arrow );
        p_sys->windows.clear();
    }
    /* Windows looks at the pointer again when the mouse "moves"; VLC does the same */
    if( GetCursorPos( &p ) )
    {
        HWND w = WindowFromPoint( p );
        if( w && IsVideo( w ) )
            SetCursorPos( p.x, p.y );
    }
}

hand_c::~hand_c()
{
    Show( VLC );
    delete p_sys;
}

#else
#include <initializer_list>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xcb/xcb.h>

/* loaded when needed, so the plugin also works where there is no X11 */
#define XCB_FUNCTIONS(F) \
    F(xcb_connect) F(xcb_connection_has_error) F(xcb_disconnect) F(xcb_get_setup) F(xcb_setup_roots_iterator) \
    F(xcb_generate_id) F(xcb_open_font) F(xcb_create_glyph_cursor) F(xcb_change_window_attributes) F(xcb_flush) \
    F(xcb_query_pointer) F(xcb_query_pointer_reply) F(xcb_intern_atom) F(xcb_intern_atom_reply) \
    F(xcb_get_property) F(xcb_get_property_reply) F(xcb_get_property_value) F(xcb_get_property_value_length) F(xcb_poll_for_event)

struct hand_c::sys_t
{
#define F(n) decltype( &::n ) n = nullptr;
    XCB_FUNCTIONS(F)
#undef F
    void *lib = nullptr;
    xcb_connection_t *c = nullptr;
    xcb_window_t root = 0;
    xcb_window_t window = 0;    /* the one that has the hand now */
    xcb_atom_t   pid = 0;
    xcb_cursor_t hand = 0;
    xcb_cursor_t arrow = 0;

    bool Open();
    xcb_window_t UnderMouse();
    void Define( xcb_window_t w, xcb_cursor_t cur )
    {
        const uint32_t v = cur;
        xcb_change_window_attributes( c, w, XCB_CW_CURSOR, &v );
    }
    ~sys_t()
    {
        if( c )
            xcb_disconnect( c );
        if( lib )
            dlclose( lib );
    }
};

bool hand_c::sys_t::Open()
{
    lib = dlopen( "libxcb.so.1", RTLD_NOW | RTLD_LOCAL );
    if( !lib )
        return false;
#define F(n) if( !( n = (decltype( n ))dlsym( lib, #n ) ) ) return false;
    XCB_FUNCTIONS(F)
#undef F
    int i_screen = 0;
    c = xcb_connect( NULL, &i_screen );
    if( xcb_connection_has_error( c ) )
        return false;
    xcb_screen_iterator_t it = xcb_setup_roots_iterator( xcb_get_setup( c ) );
    if( !it.data )
        return false;
    root = it.data->root;

    xcb_intern_atom_reply_t *a = xcb_intern_atom_reply( c, xcb_intern_atom( c, 1, 11, "_NET_WM_PID" ), NULL );
    if( a )
        pid = a->atom;
    free( a );
    if( !pid )
        return false;

    /* the pointers of the desktop's theme */
    void *t = dlopen( "libxcb-cursor.so.0", RTLD_NOW | RTLD_LOCAL );
    if( t )
    {
        typedef int (*new_t)( xcb_connection_t *, xcb_screen_t *, void ** );
        typedef xcb_cursor_t (*load_t)( void *, const char * );
        typedef void (*free_t)( void * );
        const new_t  f_new  = (new_t)dlsym( t, "xcb_cursor_context_new" );
        const load_t f_load = (load_t)dlsym( t, "xcb_cursor_load_cursor" );
        const free_t f_free = (free_t)dlsym( t, "xcb_cursor_context_free" );
        void *ctx = NULL;
        if( f_new && f_load && f_free && f_new( c, it.data, &ctx ) >= 0 )
        {
            for( const char *name : { "pointer", "hand2", "pointing_hand", "hand1" } )
                if( !hand )
                    hand = f_load( ctx, name );
            for( const char *name : { "default", "left_ptr" } )
                if( !arrow )
                    arrow = f_load( ctx, name );
            f_free( ctx );
        }
        dlclose( t );
    }
    /* the plain ones every X11 has */
    if( !hand || !arrow )
    {
        const xcb_font_t font = xcb_generate_id( c );
        xcb_open_font( c, font, 6, "cursor" );
        const auto Glyph = [&]( uint16_t i )
        {
            const xcb_cursor_t cur = xcb_generate_id( c );
            xcb_create_glyph_cursor( c, cur, font, font, i, i + 1, 0, 0, 0, 0xffff, 0xffff, 0xffff );
            return cur;
        };
        if( !hand )
            hand = Glyph( 60 );
        if( !arrow )
            arrow = Glyph( 68 );
    }
    return true;
}

/* the innermost window under the mouse, if it is in a window of this VLC */
xcb_window_t hand_c::sys_t::UnderMouse()
{
    bool b_mine = false;
    xcb_window_t w = root;
    for( int i = 0; i < 32; i++ )
    {
        xcb_query_pointer_reply_t *p = xcb_query_pointer_reply( c, xcb_query_pointer( c, w ), NULL );
        const xcb_window_t child = p ? p->child : 0;
        free( p );
        if( !child )
            break;
        w = child;
        if( b_mine )
            continue;
        xcb_get_property_reply_t *r = xcb_get_property_reply( c, xcb_get_property( c, 0, w, pid, XCB_ATOM_CARDINAL, 0, 1 ), NULL );
        if( r && xcb_get_property_value_length( r ) == 4 )
        {
            uint32_t v;
            memcpy( &v, xcb_get_property_value( r ), 4 );
            b_mine = v == (uint32_t)getpid();
        }
        free( r );
    }
    return b_mine ? w : 0;
}

void hand_c::Show( pointer_t pointer )
{
    if( !p_sys )
    {
        if( pointer == VLC )
            return;
        p_sys = new sys_t;
        if( !p_sys->Open() )
        {
            /* no X11: stays without a connection, so this is tried only once */
            if( p_sys->c )
                p_sys->xcb_disconnect( p_sys->c );
            p_sys->c = nullptr;
        }
    }
    if( !p_sys->c || p_sys->xcb_connection_has_error( p_sys->c ) )
        return;

    /* VLC makes a new window for every page, often with the number of the old one: always set it again.
     * After a film VLC can leave its own arrow hidden, so the arrow is set in menus too. */
    const xcb_window_t w = pointer == VLC ? 0 : p_sys->UnderMouse();
    if( p_sys->window && p_sys->window != w )
        p_sys->Define( p_sys->window, XCB_CURSOR_NONE );
    if( w )
        p_sys->Define( w, pointer == HAND ? p_sys->hand : p_sys->arrow );
    p_sys->window = w;
    p_sys->xcb_flush( p_sys->c );
    /* a window can be gone already: such errors are only read and dropped */
    while( xcb_generic_event_t *e = p_sys->xcb_poll_for_event( p_sys->c ) )
        free( e );
}

hand_c::~hand_c()
{
    Show( VLC );
    delete p_sys;
}
#endif
