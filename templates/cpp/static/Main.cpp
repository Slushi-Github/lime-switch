#include <stdio.h>

#include <switch.h>
#include <unistd.h>
#include <cstdlib>
#include <stdlib.h>

// OpenAL-Soft on DevKitPro is built with its SDL2 backend, which needs SDL's
// audio subsystem running before alcOpenDevice() can find a device.
#include <SDL2/SDL.h>
#include <AL/alc.h>

// Crash handler from HxNXRuntime. It logs the reason and
// a backtrace to the SD card and ends the process cleanly, so catchable errors
// do not reach Horizon's fatal-error dialog.
extern "C" void nxCrashInstall(const char *logPath);
extern "C" void nxCrashSetProgram(const char *program);
extern "C" void nxCrashAddAddon(const char *addon);
extern "C" void nxCrashSetPhase(const char *phase);
extern "C" void nxCrashReport(const char *reason);
extern "C" void nxCrashFinish(void);
extern "C" void nxCrashSetShutdownHook(void (*hook) (void));

// Applet-mode guard from HxNXRuntime. It returns immediately when the program
// runs as a normal application; otherwise it draws a notice and exits cleanly
// so the loader goes back to hbmenu. It runs the same shutdown hook as the
// crash handler before leaving.
extern "C" void nxAppletModeGuard(const char *program);
extern "C" void nxAppletModeSetShutdownHook(void (*hook) (void));

extern "C" const char *hxRunLibrary();
extern "C" void hxcpp_set_top_of_stack();

extern "C" int zlib_register_prims();
extern "C" int lime_cairo_register_prims();
extern "C" int lime_openal_register_prims();
extern "C" int lime_sdl_sound_register_prims();
extern "C" void lime_switch_sdl_sound_stubs_anchor();
extern "C" int lime_vorbis_register_prims();
::foreach ndlls::::if (registerStatics)::
extern "C" int ::nameSafe::_register_prims();::end::::end::

static int s_nxlinkSocket = -1;

// nxlinkConnectToHost() dup2()s its socket onto stdout and stderr, so closing
// the fd it returns is not enough: the two standard streams keep the TCP
// connection open and nxlink on the host never sees the end of the stream.
// These hold the original descriptors so deInitNXLink() can put them back.
static int s_stdoutBackup = -1;
static int s_stderrBackup = -1;

// nxlink uses the socket that HxNXRuntime initializes before main(), so this
// only opens the remote stdio channel. The socket lifecycle stays in the
// runtime, not here.
static void initNXLink()
{
	fflush (stdout);
	fflush (stderr);

	s_stdoutBackup = dup (STDOUT_FILENO);
	s_stderrBackup = dup (STDERR_FILENO);

	s_nxlinkSocket = nxlinkStdio();

	if (s_nxlinkSocket >= 0)
	{
		printf ("[lime-switch/Main:initNXLink]: Connected to nxlink!\n");
	}
	else
	{
		printf ("[lime-switch/Main:initNXLink]: nxlink is not available\n");
		s_nxlinkSocket = -1;

		// Nothing was redirected on failure; drop the backups.
		if (s_stdoutBackup >= 0)
		{
			close (s_stdoutBackup);
			s_stdoutBackup = -1;
		}

		if (s_stderrBackup >= 0)
		{
			close (s_stderrBackup);
			s_stderrBackup = -1;
		}
	}

	fflush (stdout);
}

static void deInitNXLink()
{
	if (s_nxlinkSocket < 0)
	{
		return;
	}

	// Send whatever is still pending before the socket goes away.
	fflush (stdout);
	fflush (stderr);

	// Detach the socket from the standard streams. If the original descriptor
	// could not be duplicated, closing the stream is the only way to drop that
	// reference.
	if (s_stdoutBackup >= 0)
	{
		if (dup2 (s_stdoutBackup, STDOUT_FILENO) < 0)
		{
			close (STDOUT_FILENO);
		}

		close (s_stdoutBackup);
	}
	else
	{
		close (STDOUT_FILENO);
	}

	if (s_stderrBackup >= 0)
	{
		if (dup2 (s_stderrBackup, STDERR_FILENO) < 0)
		{
			close (STDERR_FILENO);
		}

		close (s_stderrBackup);
	}
	else
	{
		close (STDERR_FILENO);
	}

	s_stdoutBackup = -1;
	s_stderrBackup = -1;

	// Last reference: this is what lets nxlink on the host finish.
	close (s_nxlinkSocket);
	s_nxlinkSocket = -1;
}

#ifndef LIME_SWITCH_NO_ROMFS
static bool s_romfsMounted = false;
#endif

// The shutdown a clean exit performs. The HxNXRuntime crash handler calls it before SDL_Quit() and
// before handing the process back to the loader, so OpenAL (SDL2-backed), romfs,
// and the nxlink socket are all closed cleanly. It is also registered with
// atexit() so Lime's System.exit() (which ends in Sys.exit() and never returns
// from hxRunLibrary()) closes them the same way.
static bool s_shutdownDone = false;

static void switchShutdown()
{
	if (s_shutdownDone)
	{
		return;
	}

	s_shutdownDone = true;

	ALCcontext *alCtx = alcGetCurrentContext();

	if (alCtx != NULL)
	{
		ALCdevice *alDev = alcGetContextsDevice(alCtx);
		alcMakeContextCurrent(NULL);
		alcDestroyContext(alCtx);

		if (alDev != NULL)
		{
			alcCloseDevice(alDev);
		}
	}

	#ifndef LIME_SWITCH_NO_ROMFS
	if (s_romfsMounted)
	{
		romfsExit();
		s_romfsMounted = false;
	}
	#endif // LIME_SWITCH_NO_ROMFS

	// Diagnostic: log the socket value before closing.
	if (s_nxlinkSocket >= 0)
	{
		printf("[lime-switch/Main:switchShutdown]: closing nxlink socket %d\n", s_nxlinkSocket);
		fflush(stdout);
	}
	else
	{
		printf("[lime-switch/Main:switchShutdown]: nxlink socket already closed (%d)\n", s_nxlinkSocket);
		fflush(stdout);
	}

	deInitNXLink();
}

extern "C" int main(int argc, char *argv[]) {
	// Lime apps normally quit through lime.system.System.exit(), which ends in
	// Haxe's Sys.exit() -> exit(): main() never returns and the explicit
	// switchShutdown() at the bottom is skipped. Registering it here closes
	// nxlink (and OpenAL/romfs) on that path too. HxNXRuntime registers its
	// own socket exit before main(), so it still runs after this one.
	std::atexit(switchShutdown);

	// A crash and the applet guard clean up the same things a clean exit does.
	nxCrashSetShutdownHook(switchShutdown);

	// Open nxlink before the applet guard so the guard can close it exactly
	// like the crash handler. Without a host (__nxlink_host is zero, e.g. when
	// the NRO is launched from the Album) nxlinkStdio() fails immediately.
	initNXLink();

	// Applet mode (the one the Album uses) has less memory than a full
	// application. When the project opts in with LIME_SWITCH_NO_APPLET, refuse
	// to start there instead of running out of memory. This runs before romfs,
	// SDL and Haxe, and exits through the same shutdown hook as a crash.
	::if LIME_SWITCH_NO_APPLET::
	nxAppletModeSetShutdownHook(switchShutdown);
	nxAppletModeGuard("::APP_FILE::");
	::end::

	// The crash screen names the program and what it runs on. Extras are
	// free-form tags; this target always adds its own name.
	nxCrashSetProgram("::APP_FILE::");
	nxCrashAddAddon("lime-switch");

	// Crash logs are one file per crash. When the project keeps its assets on
	// the SD card the folder is known in advance and the report is written
	// immediately; otherwise NXCrash asks on the crash screen (MINUS) and uses
	// sdmc:/switch/nativeCrashes.
	::if LIME_SWITCH_ROOT_PATH::
	nxCrashInstall("::LIME_SWITCH_ROOT_PATH::/nativeCrashes");
	::else::
	nxCrashInstall(NULL);
	::end::

	nxCrashSetPhase("initialize");

	setvbuf(stdout, NULL, _IONBF, 0);

	// A project can use Mesa's desktop OpenGL with the Haxe
	// define LIME_SWITCH_DESKTOP_GL. SwitchPlatform exposes it as a template
	// value, and SDL (already compiled into liblime.a) reads this hint when
	// its Switch video driver creates the GL context.
	::if LIME_SWITCH_DESKTOP_GL::
	SDL_SetHint("LIME_SWITCH_GL", "desktop");
	::end::

	// Mesa/NVK prints two lines to stderr on every Vulkan startup (the
	// non-conformance warning and the WSI zero-copy notice). They work, but
	// they are noise in nxlink logs, so silence those two specific notices by
	// default via Mesa's own switches. overwrite=0: a project that set the
	// variables itself keeps its choice.
	//
	// The conformance warning is an fprintf gated by
	// MESA_VK_IGNORE_CONFORMANCE_WARNING. The zero-copy line goes through
	// mesa_log(), whose output is selected by MESA_LOG: "null" matches no
	// logger, so nothing is printed. (MESA_LOG_LEVEL does not exist in the
	// prebuilt Mesa 25.0.7 libvulkan.a, and MESA_DEBUG does not gate
	// mesa_logi() in release builds.) Note MESA_LOG=null silences the whole
	// Mesa logger, errors included; Mesa failures that matter still surface
	// as Vulkan error returns.
	::if LIME_SWITCH_VULKAN::
	setenv("MESA_VK_IGNORE_CONFORMANCE_WARNING", "1", 0);
	setenv("MESA_LOG", "null", 0);
	::end::

	#ifndef LIME_SWITCH_NO_ROMFS
	nxCrashSetPhase("romfs");
	Result romfsResult = romfsInit();

	if (R_SUCCEEDED(romfsResult))
	{
		printf("[lime-switch/Main:main] RomFS Init Successful!\n");
		s_romfsMounted = true;
	}
	else
	{
		printf("[lime-switch/Main:main] RomFS Init Failed: %08X\n", romfsResult);
	}

	fflush(stdout);
	#endif // LIME_SWITCH_NO_ROMFS

	// DevKitPro's OpenAL-Soft is built with its SDL2 backend, so alcOpenDevice()
	// only finds a device once SDL's audio subsystem is running. Lime creates
	// its OpenAL device from Lime's AudioManager.init(), which runs during
	// Lime's NativeApplication.new(), before Lime's own SDL video init. Bring audio
	// up here, as early as possible, so the device opens on the first attempt.
	nxCrashSetPhase("sdl-audio");
	printf("[lime-switch/Main:main] Initializing the SDL audio subsystem...\n");
	fflush(stdout);

	if (SDL_InitSubSystem(SDL_INIT_AUDIO) != 0)
	{
		printf("[lime-switch/Main:main] SDL audio subsystem failed: %s\n", SDL_GetError());
		fflush(stdout);
	}

	nxCrashSetPhase("hxcpp");
	printf("[lime-switch/Main:main] Starting HXCPP...\n");
	fflush(stdout);

	hxcpp_set_top_of_stack();

	zlib_register_prims();
	lime_cairo_register_prims();
	lime_openal_register_prims();
	lime_sdl_sound_register_prims();
	lime_switch_sdl_sound_stubs_anchor();
	lime_vorbis_register_prims();
	::foreach ndlls::::if (registerStatics)::
	::nameSafe::_register_prims();::end::::end::

	printf("[lime-switch/Main:main] We're ready... Entering hxRunLibrary!\n");
	fflush(stdout);

	nxCrashSetPhase("Haxe main");

	const char *err = NULL;
	err = hxRunLibrary();

	if (err) {
		printf("[lime-switch/Main:main] hxRunLibrary failed with error: %s\n", err);

		// An uncaught Haxe exception: no stack is left to unwind, but the log
		// still gets the message and the process still exits without the
		// console's fatal-error dialog.
		nxCrashSetPhase("Haxe main");
		nxCrashReport(err);

		switchShutdown();
		return -1;
	}

	nxCrashFinish();
	switchShutdown();
	return 0;
}
