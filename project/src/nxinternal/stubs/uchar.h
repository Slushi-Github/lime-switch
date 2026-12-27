#ifndef LIME_SWITCH_UCHAR_H
#define LIME_SWITCH_UCHAR_H

// devkitA64's newlib does not ship <uchar.h>. HashLink's hl.h includes it only
// to obtain char16_t for its `uchar` typedef; in C++11 char16_t/char32_t are
// built-in types, so an empty header is enough. Freestanding C builds keep the
// compiler-provided typedefs.
#ifndef __cplusplus

typedef __CHAR16_TYPE__ char16_t;
typedef __CHAR32_TYPE__ char32_t;

#endif

#endif
