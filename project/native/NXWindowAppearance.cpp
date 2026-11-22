// Without HX_LINUX the X11 appearance code is skipped and the public
// functions become no-ops, which is what the Switch backend expects.

#ifdef HX_LINUX
#undef HX_LINUX
#endif

#include "../src/ui/WindowAppearance.cpp"
