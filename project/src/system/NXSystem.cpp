// lime-switch: NXSystem.cpp
//
// System.cpp only uses HX_LINUX for a glibc compatibility shim (__fdelt_chk /
// __NFDBITS), which devkitA64's newlib does not provide. Undefining HX_LINUX
// for this translation unit leaves the rest of the file unchanged.

#ifdef HX_LINUX
#undef HX_LINUX
#endif

#include "limeUpstream/src/system/System.cpp"
