// lime-switch: NXCameraCapture.cpp
//
// VideoDecoder.h decides which video backend the platform has from the
// platform macros, and hxcpp builds Switch with its Linux toolchain, so
// HX_LINUX is defined and VideoDecoder.h claims LIME_VIDEO_GSTREAMER.
// CameraCapture.cpp only compiles its fallbacks when no backend is claimed,
// so GetDevices, GetPermissionStatus, IsSupported, Open and RequestPermission
// were left undefined: Switch has no camera backend at all.
//
// Undefining HX_LINUX for this translation unit only makes VideoDecoder.h
// claim no backend, so the fallbacks are built. The video backend itself is
// unaffected: NXVideoDecoder.cpp supplies VideoBackend::Create and
// VideoBackend::IsSupported.

#ifdef HX_LINUX
#undef HX_LINUX
#endif

// Include the original source unchanged
#include "limeUpstream/src/media/CameraCapture.cpp"
