// lime-switch: NXExternalInterface.cpp
//
// Lime's ExternalInterface.cpp compiles lime_system_open_url() on Switch, but
// its body is guarded by IPHONE/HX_WINDOWS and ends up empty, so
// lime.system.System.openURL() does nothing.
//
// This wrapper includes Lime's ExternalInterface.cpp with only that function
// renamed out of the way, then defines the Switch implementation using
// libnx's web applet. The web applet is only available to real Applications:
// launching it from applet mode (hbmenu) crashes the console, so the call is
// ignored there.

#ifndef STATIC_LINK
#define IMPLEMENT_API
#endif

#if defined(HX_WINDOWS) || defined(HX_MACOS) || defined(HX_LINUX)
#define NEKO_COMPATIBLE
#endif

#include <system/CFFI.h>

#ifdef STATIC_LINK
// DEFINE_PRIME2v() token-pastes the function name before expanding it, so a
// plain rename macro for lime_system_open_url would rename the function but
// leave its prime symbols under the original name. Expand the argument first
// for all primes in this translation unit (identity for every other name).
#undef DEFINE_PRIME2v
#define DEFINE_PRIME2v(func) DEFINE_PRIME2v_EXPANDED(func)
#define DEFINE_PRIME2v_EXPANDED(func) extern "C" { \
  PRIME_EXPORT void *func##__prime(const char *inSig) { \
     if (!cffi::CheckSig2(func,inSig)) return 0; return cffi::alloc_pointer((void*)&func); } \
  value func##__wrap(PRIME_ARG_DECL2) { func(PRIME_ARG_LIST2); return alloc_null(); } \
  PRIME_EXPORT void *func##__2() { return (void*)(&func##__wrap); } \
  int __reg_##func##__prime = hx_register_prim(#func "__prime",(void *)(&func##__prime)); \
  int __reg_##func = hx_register_prim(#func "__2",(void *)(&func##__wrap)); \
}
#endif

#define lime_system_open_url lime_switch_upstream_lime_system_open_url
#include "limeUpstream/src/ExternalInterface.cpp"
#undef lime_system_open_url

#include <switch.h>

namespace lime {

	void lime_system_open_url (HxString url, HxString target) {

		(void)target;

		// Launching the web applet is only allowed for a real Application.
		// From applet mode (for example hbmenu) it crashes the console.
		if (appletGetAppletType() != AppletType_Application) {
			printf ("[lime-switch] System.openURL: unavailable in applet mode\n");
			fflush (stdout);
			return;
		}

		const char* urlString = hxs_utf8 (url, nullptr);
		if (urlString == nullptr || urlString[0] == '\0') return;

		WebCommonConfig config;
		WebCommonReply reply;
		Result rc = webPageCreate (&config, urlString);

		if (R_SUCCEEDED (rc)) {
			rc = webConfigSetWhitelist (&config, "^https?://.*");
		}

		if (R_SUCCEEDED (rc)) {
			rc = webConfigShow (&config, &reply);
		}

		if (R_FAILED (rc)) {
			printf ("[lime-switch] System.openURL: web applet failed (0x%x)\n", rc);
			fflush (stdout);
		}

	}

	DEFINE_PRIME2v (lime_system_open_url);

}
