// lime-switch: NXNetworkInterfaceStub.cpp
//
// Lime's NetworkInterfaceBindings.cpp includes <ifaddrs.h> on every target
// that is not Windows or WinRT, and devkitA64 does not provide it, so that
// translation unit cannot be compiled for Switch. ExternalInterface.cpp still
// declares lime_network_interface_register_prims() unconditionally, so this
// file supplies it along with the two primes. Switch reports the feature as
// unavailable instead of leaving the primitives unregistered, which makes the
// loader print "Primitive not found" at startup.
//
// lime_register_prims() calls lime_network_interface_register_prims(), so the
// linker pulls this translation unit out of liblime.a and the DEFINE_PRIME
// initializers below run.

#include <system/CFFI.h>

namespace lime {
	value lime_network_interface_get_interfaces() {
		return alloc_null();
	}

	bool lime_network_interface_is_supported() {
		return false;
	}

	DEFINE_PRIME0 (lime_network_interface_get_interfaces);
	DEFINE_PRIME0 (lime_network_interface_is_supported);
}

extern "C" int lime_network_interface_register_prims() {
	return 0;
}
