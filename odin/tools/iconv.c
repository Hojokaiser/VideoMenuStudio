// SDL's library asks for the big libiconv, although Linux can convert text itself. This hands its calls on.
#include <iconv.h>
iconv_t libiconv_open(const char *to, const char *from) {return iconv_open(to, from);}
size_t libiconv(iconv_t c, char **in, size_t *a, char **out, size_t *b) {return iconv(c, in, a, out, b);}
int libiconv_close(iconv_t c) {return iconv_close(c);}
