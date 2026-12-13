// OpenGL.h is pre-included while HX_LINUX is still defined so the SDL_opengl.h
// branch (and NEED_EXTENSIONS / DYNAMIC_OGL) is selected. HX_LINUX is then
// undefined for the original file, which disables the X11 / GLX / software-GL
// paths and avoids depending on Xlib.
//
// SDL_ShowSimpleMessageBox is redirected to a libnx error applet. libnx only
// allows that applet when running as a real application, not as an applet.

#include "../src/graphics/opengl/OpenGL.h"

#include <string>
#include <switch.h>

#include <SDL_video.h>
#include <SDL_vulkan.h>

#include <stdint.h>
#include <string.h>

extern "C" int lime_switch_show_message_box(unsigned int flags, const char* title, const char* message, void* window);

#define SDL_ShowSimpleMessageBox lime_switch_show_message_box

// Lime never asks SDL for a specific GL version on Switch, so whatever EGL
// decides to return is what the whole renderer uses. Log it once the context
// exists, from the same place every backend goes through.
extern "C" SDL_GLContext lime_switch_gl_create_context(SDL_Window* window);

#define SDL_GL_CreateContext lime_switch_gl_create_context

// mesa-switch's prebuilt Mesa 25.0.7 NVK is older than the upstream Tegra fix
// that flags sysmem memory types as DEVICE_LOCAL. On this UMA console every
// allocation is device-local, but Lime's memory type search matches the flag
// exactly and otherwise fails with "Failed to find a compatible Vulkan memory
// type" for every image. Wrap the vkGetInstanceProcAddr pointer SDL hands out
// so vkGetPhysicalDeviceMemoryProperties reports the flag when the driver omits
// it. Drivers that already report it are passed through untouched.
extern "C" void* lime_switch_vulkan_get_instance_proc_addr();

#define SDL_Vulkan_GetVkGetInstanceProcAddr lime_switch_vulkan_get_instance_proc_addr

#ifdef HX_LINUX
#undef HX_LINUX
#endif

// Include original SDLWindow.cpp without modifying it
#include "../src/backend/sdl/SDLWindow.cpp"

#undef SDL_GL_CreateContext
#undef SDL_Vulkan_GetVkGetInstanceProcAddr

namespace {

	// Layout mirrors VkPhysicalDeviceMemoryProperties. Spelled out here instead
	// of including <vulkan/vulkan.h> so this override does not depend on the
	// staged Khronos headers.
	const unsigned int LIME_SWITCH_VK_MAX_MEMORY_TYPES = 32;
	const unsigned int LIME_SWITCH_VK_MAX_MEMORY_HEAPS = 16;
	const unsigned int LIME_SWITCH_VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT = 0x00000001u;
	const unsigned int LIME_SWITCH_VK_MEMORY_HEAP_DEVICE_LOCAL_BIT = 0x00000001u;

	struct LimeSwitchVkMemoryType {

		unsigned int propertyFlags;
		unsigned int heapIndex;

	};

	struct LimeSwitchVkMemoryHeap {

		uint64_t size;
		unsigned int flags;

	};

	struct LimeSwitchVkPhysicalDeviceMemoryProperties {

		unsigned int memoryTypeCount;
		LimeSwitchVkMemoryType memoryTypes[LIME_SWITCH_VK_MAX_MEMORY_TYPES];
		unsigned int memoryHeapCount;
		LimeSwitchVkMemoryHeap memoryHeaps[LIME_SWITCH_VK_MAX_MEMORY_HEAPS];

	};

	typedef void (*LimeSwitchVoidFunction)();
	typedef LimeSwitchVoidFunction (*LimeSwitchGetInstanceProcAddr)(void*, const char*);
	typedef void (*LimeSwitchGetPhysicalDeviceMemoryProperties)(void*, LimeSwitchVkPhysicalDeviceMemoryProperties*);

	LimeSwitchGetInstanceProcAddr lime_switch_real_get_instance_proc_addr = NULL;
	void* lime_switch_memory_properties_instance = NULL;

	void lime_switch_get_physical_device_memory_properties (void* physicalDevice, LimeSwitchVkPhysicalDeviceMemoryProperties* properties) {

		if (lime_switch_real_get_instance_proc_addr == NULL) {

			return;

		}

		LimeSwitchGetPhysicalDeviceMemoryProperties getProperties =
			(LimeSwitchGetPhysicalDeviceMemoryProperties)lime_switch_real_get_instance_proc_addr (lime_switch_memory_properties_instance,
				"vkGetPhysicalDeviceMemoryProperties");

		if (getProperties == NULL) {

			return;

		}

		getProperties (physicalDevice, properties);

		if (properties == NULL || properties->memoryTypeCount == 0) {

			return;

		}

		for (unsigned int i = 0; i < properties->memoryTypeCount && i < LIME_SWITCH_VK_MAX_MEMORY_TYPES; ++i) {

			if (properties->memoryTypes[i].propertyFlags & LIME_SWITCH_VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT) {

				return;

			}

		}

		for (unsigned int i = 0; i < properties->memoryTypeCount && i < LIME_SWITCH_VK_MAX_MEMORY_TYPES; ++i) {

			properties->memoryTypes[i].propertyFlags |= LIME_SWITCH_VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;

		}

		for (unsigned int i = 0; i < properties->memoryHeapCount && i < LIME_SWITCH_VK_MAX_MEMORY_HEAPS; ++i) {

			properties->memoryHeaps[i].flags |= LIME_SWITCH_VK_MEMORY_HEAP_DEVICE_LOCAL_BIT;

		}

	}

	LimeSwitchVoidFunction lime_switch_get_instance_proc_addr (void* instance, const char* name) {

		if (lime_switch_real_get_instance_proc_addr == NULL) {

			return NULL;

		}

		LimeSwitchVoidFunction result = lime_switch_real_get_instance_proc_addr (instance, name);

		if (result != NULL && instance != NULL && name != NULL && strcmp (name, "vkGetPhysicalDeviceMemoryProperties") == 0) {

			lime_switch_memory_properties_instance = instance;
			return (LimeSwitchVoidFunction)lime_switch_get_physical_device_memory_properties;

		}

		return result;

	}

}

extern "C" void* lime_switch_vulkan_get_instance_proc_addr () {

	void* raw = SDL_Vulkan_GetVkGetInstanceProcAddr ();

	lime_switch_real_get_instance_proc_addr = (LimeSwitchGetInstanceProcAddr)raw;

	if (lime_switch_real_get_instance_proc_addr == NULL) {

		return NULL;

	}

	return (void*)(LimeSwitchVoidFunction)lime_switch_get_instance_proc_addr;

}

namespace {
	typedef const unsigned char* (*GLGetString)(unsigned int name);
	typedef const char* (*EGLQueryString)(void* display, int name);
	typedef void* (*EGLGetCurrentDisplay)(void);

	void LogGLInfo () {
		bool any = false;

		GLGetString getString = (GLGetString)SDL_GL_GetProcAddress("glGetString");

		if (getString != NULL) {
			// GL_VENDOR, GL_RENDERER, GL_VERSION, GL_SHADING_LANGUAGE_VERSION
			unsigned int names[] = { 0x1F00, 0x1F01, 0x1F02, 0x8B8C };
			const char* labels[] = { "vendor", "renderer", "version", "shading language" };

			for (int i = 0; i < 4; ++i) {

				const char* value = (const char*)getString (names[i]);

				if (value != NULL && value[0] != '\0') {
					printf("[lime-switch] OpenGL %s: %s\n", labels[i], value);
					any = true;
				}
			}
		}

		EGLGetCurrentDisplay getCurrentDisplay = (EGLGetCurrentDisplay)SDL_GL_GetProcAddress("eglGetCurrentDisplay");
		EGLQueryString queryString = (EGLQueryString)SDL_GL_GetProcAddress("eglQueryString");

		if (getCurrentDisplay != NULL && queryString != NULL) {

			void* display = getCurrentDisplay();

			if (display != NULL) {

				// EGL_VENDOR, EGL_VERSION
				unsigned int names[] = { 0x3053, 0x3054 };
				const char* labels[] = { "vendor", "version" };

				for (int i = 0; i < 2; ++i) {

					const char* value = queryString (display, names[i]);

					if (value != NULL && value[0] != '\0') {
						printf("[lime-switch] EGL %s: %s\n", labels[i], value);
						any = true;
					}
				}
			}
		}

		if (any) {
			fflush (stdout);
		}
	}
}

extern "C" SDL_GLContext lime_switch_gl_create_context(SDL_Window* window) {

	SDL_GLContext context = SDL_GL_CreateContext(window);

	if (context != NULL) {
		// SDL_GL_CreateContext() makes the new context current on this thread.
		LogGLInfo();
	} else {
		printf("[lime-switch] OpenGL context creation failed: %s\n", SDL_GetError ());
		fflush(stdout);

	}
	return context;
}

extern "C" int lime_switch_show_message_box(unsigned int flags, const char* title, const char* message, void* window) {
	(void)flags;
	(void)window;

	// libnx only allows the error applet when running as a real application, not as an applet.
	// If you try to call this from an applet, it will return in a crash. This check prevents that and returns a failure code instead.
	if (appletGetAppletType() != AppletType_Application) {
		return 2;
	}

	const char* safe_title = (title && title[0] != '\0') ? title : nullptr;
	const char* safe_msg   = (message && message[0] != '\0') ? message : "";

	std::string combined;
	if (safe_title && safe_msg[0] != '\0') {
		combined = std::string(safe_title) + "\n--------\n" + safe_msg;
	} else if (safe_title) {
		combined = safe_title;
	} else {
		combined = safe_msg;
	}

	ErrorApplicationConfig config;
	Result rc = errorApplicationCreate(&config, combined.c_str(), "");

	if (R_FAILED(rc)) {
		return 1;
	}

	rc = errorApplicationShow(&config);

	return R_SUCCEEDED(rc) ? 0 : 1;
}
