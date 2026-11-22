// lime-switch: SDLSoundStubs.cpp
//
// Lime 8.4 declares the lime_sdl_sound_* CFFI primes unconditionally in
// NativeCFFI.hx, so hxcpp tries to load them at startup on every native
// target. Switch does not build SDL_sound: audio output is OpenAL Soft and
// decoding uses Lime's Vorbis bindings (Ogg) and its PCM decoder (WAV).
// Without these stubs the loader prints "Primitive not found" for each one.
//
// They are never called. The Haxe side is built without `lime_sdl_sound`
// (see SwitchPlatform.hx), so AudioBuffer and NativeAudioSource take the
// OpenAL/Vorbis paths. If the real SDL_sound bindings are ever compiled,
// this file steps aside.

#ifndef LIME_SDL_SOUND
#include <system/CFFI.h>

namespace lime {
	value lime_sdl_sound_get_info_from_bytes(value bytes) {
		return alloc_null();
	}

	value lime_sdl_sound_get_info_from_file(HxString path) {
		return alloc_null();
	}

	value lime_sdl_sound_stream_from_bytes(value bytes) {
		return alloc_null ();
	}

	value lime_sdl_sound_stream_from_file(HxString path) {
		return alloc_null ();
	}

	int lime_sdl_sound_stream_read(value stream, value buffer, int length) {
		return 0;
	}

	bool lime_sdl_sound_stream_rewind(value stream) {
		return false;
	}

	bool lime_sdl_sound_stream_seek(value stream, int ms) {
		return false;
	}

	void lime_sdl_sound_stream_clear (value stream) {}

	DEFINE_PRIME1 (lime_sdl_sound_get_info_from_bytes);
	DEFINE_PRIME1 (lime_sdl_sound_get_info_from_file);
	DEFINE_PRIME1 (lime_sdl_sound_stream_from_bytes);
	DEFINE_PRIME1 (lime_sdl_sound_stream_from_file);
	DEFINE_PRIME3 (lime_sdl_sound_stream_read);
	DEFINE_PRIME1 (lime_sdl_sound_stream_rewind);
	DEFINE_PRIME2 (lime_sdl_sound_stream_seek);
	DEFINE_PRIME1v (lime_sdl_sound_stream_clear);

	// Main.cpp calls this so the linker pulls this translation unit out of
	// liblime.a; that makes the DEFINE_PRIME static initializers above run.
	extern "C" void lime_switch_sdl_sound_stubs_anchor () {}
}
#endif // LIME_SDL_SOUND
