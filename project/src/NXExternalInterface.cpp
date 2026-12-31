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
// DEFINE_PRIME2v() and DEFINE_PRIME0() token-paste the function name before
// expanding it, so a plain rename macro for lime_system_open_url or the
// locale primitives would rename the function but leave its prime symbols
// under the original name. Expand the argument first for all primes in this
// translation unit (identity for every other name).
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
#undef DEFINE_PRIME0
#define DEFINE_PRIME0(func) DEFINE_PRIME0_EXPANDED(func)
#define DEFINE_PRIME0_EXPANDED(func) extern "C" { \
  PRIME_EXPORT void *func##__prime(const char *inSig) { \
     if (!cffi::CheckSig0(func,inSig)) return 0; return cffi::alloc_pointer((void*)&func); } \
  value func##__wrap() { return cffi::ToValue( func() ); } \
  PRIME_EXPORT void *func##__0() { return (void*)(&func##__wrap); } \
  int __reg_##func##__prime = hx_register_prim(#func "__prime",(void *)(&func##__prime)); \
  int __reg_##func = hx_register_prim(#func "__0",(void *)(&func##__wrap)); \
}
#endif

#define lime_system_open_url lime_switch_upstream_lime_system_open_url
#define lime_locale_get_system_locale lime_switch_upstream_lime_locale_get_system_locale
#define lime_locale_get_preferred_locales lime_switch_upstream_lime_locale_get_preferred_locales
#include "limeUpstream/src/ExternalInterface.cpp"
#undef lime_locale_get_preferred_locales
#undef lime_locale_get_system_locale
#undef lime_system_open_url

#include <switch.h>

namespace {

	const char* productModelPlatformName (SetSysProductModel model) {

		switch (model) {
			case SetSysProductModel_Hoag: return "Nintendo Switch Lite";
			case SetSysProductModel_Aula: return "Nintendo Switch OLED";
			default: return "Nintendo Switch";
		}

	}

	const char* productModelDeviceModel (SetSysProductModel model) {

		switch (model) {
			case SetSysProductModel_Nx: return "Erista";
			case SetSysProductModel_Copper: return "Copper";
			case SetSysProductModel_Iowa: return "Mariko";
			case SetSysProductModel_Hoag: return "Hoag";
			case SetSysProductModel_Calcio: return "Calcio";
			case SetSysProductModel_Aula: return "Aula";
			default: return "Unknown";
		}

	}

	SetSysProductModel getProductModel () {

		SetSysProductModel model = SetSysProductModel_Invalid;

		if (R_SUCCEEDED (setsysInitialize ())) {
			if (R_FAILED (setsysGetProductModel (&model))) {
				model = SetSysProductModel_Invalid;
			}
			setsysExit ();
		}

		return model;

	}

	// Switch language codes carry regional variants where the console offers
	// them (en-US vs en-GB, es-ES vs es-419, zh-Hans vs zh-Hant, ...).
	const char* languageTag (SetLanguage language) {

		switch (language) {
			case SetLanguage_JA: return "ja-JP";
			case SetLanguage_ENUS: return "en-US";
			case SetLanguage_FR: return "fr-FR";
			case SetLanguage_DE: return "de-DE";
			case SetLanguage_IT: return "it-IT";
			case SetLanguage_ES: return "es-ES";
			case SetLanguage_ZHCN: return "zh-CN";
			case SetLanguage_KO: return "ko-KR";
			case SetLanguage_NL: return "nl-NL";
			case SetLanguage_PT: return "pt-PT";
			case SetLanguage_RU: return "ru-RU";
			case SetLanguage_ZHTW: return "zh-TW";
			case SetLanguage_ENGB: return "en-GB";
			case SetLanguage_FRCA: return "fr-CA";
			case SetLanguage_ES419: return "es-419";
			case SetLanguage_ZHHANS: return "zh-Hans";
			case SetLanguage_ZHHANT: return "zh-Hant";
			case SetLanguage_PTBR: return "pt-BR";
			default: return "en-US";
		}

	}

	const char* systemLocaleTag () {

		const char* result = "en-US";

		if (R_SUCCEEDED (setInitialize ())) {
			u64 languageCode = 0;
			SetLanguage language;

			if (R_SUCCEEDED (setGetSystemLanguage (&languageCode)) && R_SUCCEEDED (setMakeLanguage (languageCode, &language))) {
				result = languageTag (language);
			}

			setExit ();
		}

		return result;

	}

}

namespace lime {

	value lime_switch_system_get_platform_name () {

		return alloc_string (productModelPlatformName (getProductModel ()));

	}

	value lime_switch_system_get_platform_version () {

		char versionString[32] = "Unknown";

		if (R_SUCCEEDED (setsysInitialize ())) {
			SetSysFirmwareVersion version = {};

			if (R_SUCCEEDED (setsysGetFirmwareVersion (&version))) {
				snprintf (versionString, sizeof (versionString), "%u.%u.%u", version.major, version.minor, version.micro);
			}

			setsysExit ();
		}

		return alloc_string (versionString);

	}

	value lime_switch_system_get_device_model () {

		return alloc_string (productModelDeviceModel (getProductModel ()));

	}

	value lime_switch_system_get_device_vendor () {

		return alloc_string ("Nintendo");

	}

	DEFINE_PRIME0 (lime_switch_system_get_platform_name);
	DEFINE_PRIME0 (lime_switch_system_get_platform_version);
	DEFINE_PRIME0 (lime_switch_system_get_device_model);
	DEFINE_PRIME0 (lime_switch_system_get_device_vendor);

	// Lime's Locale::GetSystemLocale() and SDL's locale backend have no Switch
	// implementation (SDL's locale driver is dummy), so both CFFI primitives
	// are replaced here with libnx's set service values.
	value lime_locale_get_system_locale () {

		return alloc_string (systemLocaleTag ());

	}

	value lime_locale_get_preferred_locales () {

		return alloc_string (systemLocaleTag ());

	}

	DEFINE_PRIME0 (lime_locale_get_system_locale);
	DEFINE_PRIME0 (lime_locale_get_preferred_locales);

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
			// ".*" is the whitelist used by BrowseNX; complex regexes like
			// "^https?://.*" are not reliably parsed by the web applet and
			// make it reject the initial URL ("This function is not available").
			rc = webConfigSetWhitelist (&config, ".*");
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
