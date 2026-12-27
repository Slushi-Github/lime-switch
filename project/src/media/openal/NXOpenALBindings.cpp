// lime-switch: NXOpenALBindings.cpp
//
// devkitPro's OpenAL Soft is 1.21.1, which predates ALC_SOFT_reopen_device and
// ALC_SOFT_system_events. Lime 8.4 calls the functions of both directly
// whenever LIME_OPENALSOFT is defined, so the original translation unit does
// not compile against the portlib's headers.
//
// The 1.25 prototypes are declared here and backed by stubs that report the
// features as unavailable: reopening a device to another output fails, and
// system events are not supported. If a newer OpenAL Soft arrives, its headers
// define the extension macros and both the declarations and the stubs step
// aside.

#include "AL/alc.h"

#ifndef ALC_SOFT_reopen_device
extern "C" ALCboolean ALC_APIENTRY alcReopenDeviceSOFT (ALCdevice* device, const ALCchar* deviceName, const ALCint* attribs);
#endif

#ifndef ALC_SOFT_system_events
typedef void (ALC_APIENTRY* ALCEVENTPROCTYPESOFT) (ALCenum eventType, ALCenum deviceType, ALCdevice* device, ALCsizei length, const ALCchar* message, void* userParam);
extern "C" ALCenum ALC_APIENTRY alcEventIsSupportedSOFT (ALCenum eventType, ALCenum deviceType);
extern "C" ALCboolean ALC_APIENTRY alcEventControlSOFT (ALCsizei count, const ALCenum* events, ALCboolean enable);
extern "C" void ALC_APIENTRY alcEventCallbackSOFT (ALCEVENTPROCTYPESOFT callback, void* userParam);
#endif

// Include the original bindings unchanged
#include "limeUpstream/src/media/openal/OpenALBindings.cpp"

#ifndef ALC_SOFT_reopen_device
extern "C" ALCboolean ALC_APIENTRY alcReopenDeviceSOFT (ALCdevice* device, const ALCchar* deviceName, const ALCint* attribs) {
	return ALC_FALSE;
}
#endif

#ifndef ALC_SOFT_system_events
extern "C" ALCenum ALC_APIENTRY alcEventIsSupportedSOFT (ALCenum eventType, ALCenum deviceType) {
	return ALC_EVENT_NOT_SUPPORTED_SOFT;
}

extern "C" ALCboolean ALC_APIENTRY alcEventControlSOFT (ALCsizei count, const ALCenum* events, ALCboolean enable) {
	return ALC_FALSE;
}

extern "C" void ALC_APIENTRY alcEventCallbackSOFT (ALCEVENTPROCTYPESOFT callback, void* userParam) {}
#endif
