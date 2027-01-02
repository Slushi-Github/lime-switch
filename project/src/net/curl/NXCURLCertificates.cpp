// lime-switch: NXCURLCertificates.cpp
//
// Lime's CURLCertificates.cpp sets CURLOPT_CAINFO_BLOB and
// CURLOPT_PROXY_CAINFO_BLOB, which libcurl only has since 7.71. DevKitPro's
// Switch portlibs ship libcurl 7.69.1, so this file provides the same three
// functions for that version.
//
// The libnx TLS backend of libcurl verifies against the console's built-in
// root store on its own, so no extra CA injection is needed here: the
// functions are no-ops that only keep the build working.

#include <curl/curl.h>

#include <string>

namespace lime {

	const std::string& CURL_GetCertificates () {

		static const std::string empty;
		return empty;

	}

	void CURL_SetCertificates (CURL* curl) {

		// No-op: the libnx backend uses the console's root store.

	}

	void CURL_UseOwnCertificates (CURL* curl, int option) {

		// No-op: nothing was set for us to clear.

	}

}
