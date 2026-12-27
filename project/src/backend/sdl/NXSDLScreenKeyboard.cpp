// lime-switch: NXSDLScreenKeyboard.cpp
//
// Lime's SDLScreenKeyboard for Switch, backed directly by libnx's SwkbdInline
// (switch/applets/swkbd.h). Lime's SDLWindow::SetTextInputEnabled is redirected
// here from NXSDLWindow.cpp so SDL's own Switch swkbd driver does not also open
// a keyboard.
//
// SDL's text-input event state is still toggled (without SDL_StartTextInput)
// so SDL_IsTextInputActive() reports the input as active and SDL's Switch
// video pump skips touch/hardware polling while the keyboard is up.
//
// SwkbdInline must be updated periodically on the main thread. A lightweight
// SDL timer only queues a tick event; the real swkbdInlineUpdate call happens
// in SDLScreenKeyboard::ProcessEvent, in Lime's event loop.

#include <SDL.h>
#include <switch.h>
#include <ui/WindowEvent.h>
#include "limeUpstream/src/backend/sdl/SDLScreenKeyboard.h"

#include <stdio.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

int SDL_SendKeyboardText (const char *text);

void lime_switch_text_input_start ();
void lime_switch_text_input_stop ();

#ifdef __cplusplus
}
#endif


namespace lime {


	// Registered in Init
	static Uint32 screenKeyboardEventType = 0;
	static Uint32 pumpEventType = 0;

	// The window the keyboard was last over, for an event that names no window
	static Uint32 lastWindowID = 0;

	static SwkbdInline kbd;
	static SwkbdAppearArg kbdAppearArg;
	static bool kbdInited = false;
	static bool kbdShown = false;
	static bool textInputActive = false;
	static bool inKeyboardUpdate = false;
	static SDL_TimerID pumpTimer = 0;
	static Uint32 activeWindowID = 0;

	static Uint32 RegisterEventType () {

		Uint32 type = SDL_RegisterEvents (1);

		// The first type registered is SDL_USEREVENT, which other code may push by name
		if (type == SDL_USEREVENT) {

			type = SDL_RegisterEvents (1);

		}

		if (type == (Uint32)-1) return 0;
		return type;

	}


	static void UpdateKeyboardRect (Uint32 windowID, int* x, int* y, int* width, int* height) {

		SDL_Window* window = SDL_GetKeyboardFocus ();

		if (!window && windowID != 0) {

			window = SDL_GetWindowFromID (windowID);

		}

		int windowWidth = 1280;
		int windowHeight = 720;

		if (window) {

			SDL_GetWindowSize (window, &windowWidth, &windowHeight);

		}

		// SwkbdInline coordinates are in the 1280x720 inline-keyboard space
		SwkbdRect keytop;
		SwkbdRect footer;
		SDL_zero (keytop);
		SDL_zero (footer);

		s32 count = swkbdInlineGetTouchRectangles (&kbd, &keytop, &footer);

		int minX = 0;
		int minY = 0;
		int maxX = 0;
		int maxY = 0;
		bool any = false;

		auto addRect = [&] (const SwkbdRect& rect) {

			int rx = rect.x;
			int ry = rect.y;
			int rw = rect.width;
			int rh = rect.height;

			if (rw <= 0 || rh <= 0) return;

			if (!any) {

				minX = rx;
				minY = ry;
				maxX = rx + rw;
				maxY = ry + rh;
				any = true;

			} else {

				if (rx < minX) minX = rx;
				if (ry < minY) minY = ry;
				if (rx + rw > maxX) maxX = rx + rw;
				if (ry + rh > maxY) maxY = ry + rh;

			}

		};

		if (count >= 1) addRect (keytop);
		if (count >= 2) addRect (footer);

		if (!any) {

			s32 maxHeight = swkbdInlineGetMaxHeight (&kbd);

			if (maxHeight <= 0 || maxHeight > 720) maxHeight = 450;

			minX = 0;
			minY = 720 - maxHeight;
			maxX = 1280;
			maxY = 720;

		}

		if (minX < 0) minX = 0;
		if (minY < 0) minY = 0;
		if (maxX > 1280) maxX = 1280;
		if (maxY > 720) maxY = 720;

		*x = (int)((long long)minX * windowWidth / 1280);
		*y = (int)((long long)minY * windowHeight / 720);
		*width = (int)((long long)(maxX - minX) * windowWidth / 1280);
		*height = (int)((long long)(maxY - minY) * windowHeight / 720);

	}


	static void FinishTextInput (bool keyboardDismissed) {

		if (kbdInited && kbdShown && !keyboardDismissed) {

			swkbdInlineDisappear (&kbd);

			// Outside swkbdInlineUpdate (the keyboard's own Enter/Cancel
			// callbacks run inside it, and the applet already dismisses itself)
			if (!inKeyboardUpdate) {

				swkbdInlineUpdate (&kbd, NULL);

			}

		}

		kbdShown = false;
		textInputActive = false;

		SDL_EventState (SDL_TEXTINPUT, SDL_DISABLE);
		SDL_EventState (SDL_TEXTEDITING, SDL_DISABLE);

		SDLScreenKeyboard::Push (0, false, 0, 0, 0, 0);

	}


	static void KeyboardDecidedEnter (const char* str, SwkbdDecidedEnterArg* arg) {

		if (str && str[0] != '\0') {

			SDL_SendKeyboardText (str);

		}

		FinishTextInput (true);

	}


	static void KeyboardDecidedCancel () {

		FinishTextInput (true);

	}


	static void PumpKeyboard () {

		if (!kbdInited) return;

		SwkbdState state = SwkbdState_Inactive;

		inKeyboardUpdate = true;
		swkbdInlineUpdate (&kbd, &state);
		inKeyboardUpdate = false;

		// The keyboard was closed from outside (or its applet already
		// finished). Keep ticking until the applet reports inactive.
		if (!textInputActive && state == SwkbdState_Inactive && pumpTimer != 0) {

			SDL_RemoveTimer (pumpTimer);
			pumpTimer = 0;

		}

	}


	static Uint32 PumpTimerCallback (Uint32 interval, void* param) {

		(void)param;

		if (pumpEventType != 0) {

			SDL_Event event;
			SDL_zero (event);
			event.type = pumpEventType;
			SDL_PushEvent (&event);

		}

		return interval;

	}


	void SDLScreenKeyboard::Init () {

		if (screenKeyboardEventType == 0) {

			screenKeyboardEventType = RegisterEventType ();

		}

		if (pumpEventType == 0) {

			pumpEventType = RegisterEventType ();

		}

		Observe ();

	}


	bool SDLScreenKeyboard::ProcessEvent (SDL_Event* event, WindowEvent* windowEvent) {

		if (pumpEventType != 0 && event->type == pumpEventType) {

			PumpKeyboard ();
			return false;

		}

		if (screenKeyboardEventType == 0 || event->type != screenKeyboardEventType) return false;

		int* area = (int*)event->user.data1;
		Uint32 windowID = event->user.windowID;

		if (windowID == 0) {

			SDL_Window* window = SDL_GetKeyboardFocus ();
			windowID = window ? SDL_GetWindowID (window) : lastWindowID;

		}

		if (SDL_GetWindowFromID (windowID)) {

			lastWindowID = windowID;

		}

		windowEvent->type = event->user.code ? WINDOW_SCREEN_KEYBOARD_SHOW : WINDOW_SCREEN_KEYBOARD_HIDE;
		windowEvent->windowID = windowID;
		windowEvent->x = area ? area[0] : 0;
		windowEvent->y = area ? area[1] : 0;
		windowEvent->width = area ? area[2] : 0;
		windowEvent->height = area ? area[3] : 0;

		SDL_free (area);
		return true;

	}


	bool SDLScreenKeyboard::Push (Uint32 windowID, bool shown, int x, int y, int width, int height) {

		if (screenKeyboardEventType == 0) return false;

		SDL_Event event;
		SDL_zero (event);
		event.type = screenKeyboardEventType;
		event.user.windowID = windowID;
		event.user.code = shown ? 1 : 0;

		if (shown) {

			int* area = (int*)SDL_malloc (4 * sizeof (int));
			if (!area) return false;

			area[0] = x;
			area[1] = y;
			area[2] = width;
			area[3] = height;
			event.user.data1 = area;

		}

		if (SDL_PushEvent (&event) == 1) {

			return true;

		}

		SDL_free (event.user.data1);
		return false;

	}


	void SDLScreenKeyboard::Observe () {}


	void SDLScreenKeyboard::SetType (SDL_Window* window, int type, int returnKey) {}


	bool SupportsScreenKeyboard () {

		return true;

	}


}


extern "C" void lime_switch_text_input_start () {

	if (lime::textInputActive) return;

	if (!lime::kbdInited) {

		Result rc = swkbdInlineCreate (&lime::kbd);

		if (R_FAILED (rc)) {

			printf ("[lime-switch/keyboard] swkbdInlineCreate failed: 0x%08x\n", (unsigned int)rc);
			return;

		}

		rc = swkbdInlineLaunchForLibraryApplet (&lime::kbd, SwkbdInlineMode_AppletDisplay, 0);

		if (R_FAILED (rc)) {

			printf ("[lime-switch/keyboard] swkbdInlineLaunchForLibraryApplet failed: 0x%08x\n", (unsigned int)rc);
			swkbdInlineClose (&lime::kbd);
			return;

		}

		swkbdInlineSetDecidedEnterCallback (&lime::kbd, lime::KeyboardDecidedEnter);
		swkbdInlineSetDecidedCancelCallback (&lime::kbd, lime::KeyboardDecidedCancel);
		lime::kbdInited = true;

	}

	swkbdInlineMakeAppearArg (&lime::kbdAppearArg, SwkbdType_Normal);
	swkbdInlineAppearArgSetOkButtonText (&lime::kbdAppearArg, "Submit");
	lime::kbdAppearArg.dicFlag = 1;
	lime::kbdAppearArg.returnButtonFlag = 1;

	SDL_EventState (SDL_TEXTINPUT, SDL_ENABLE);
	SDL_EventState (SDL_TEXTEDITING, SDL_ENABLE);

	swkbdInlineSetInputText (&lime::kbd, "");
	swkbdInlineSetCursorPos (&lime::kbd, 0);
	swkbdInlineUpdate (&lime::kbd, NULL);
	swkbdInlineAppear (&lime::kbd, &lime::kbdAppearArg);

	lime::textInputActive = true;
	lime::kbdShown = true;

	SDL_Window* window = SDL_GetKeyboardFocus ();
	lime::activeWindowID = window ? SDL_GetWindowID (window) : 0;

	int x = 0;
	int y = 0;
	int width = 0;
	int height = 0;
	lime::UpdateKeyboardRect (lime::activeWindowID, &x, &y, &width, &height);
	lime::SDLScreenKeyboard::Push (lime::activeWindowID, true, x, y, width, height);

	if (lime::pumpTimer == 0) {

		lime::pumpTimer = SDL_AddTimer (16, lime::PumpTimerCallback, NULL);

		if (lime::pumpTimer == 0) {

			printf ("[lime-switch/keyboard] SDL_AddTimer failed: %s\n", SDL_GetError ());

		}

	}

}


extern "C" void lime_switch_text_input_stop () {

	if (!lime::textInputActive && !lime::kbdShown) {

		SDL_EventState (SDL_TEXTINPUT, SDL_DISABLE);
		SDL_EventState (SDL_TEXTEDITING, SDL_DISABLE);
		return;

	}

	lime::FinishTextInput (false);

}


namespace lime {

	struct KeyboardShutdown {

		~KeyboardShutdown () {

			if (kbdInited) {

				swkbdInlineClose (&kbd);
				kbdInited = false;

			}

		}

	};

	static KeyboardShutdown keyboardShutdown;

}
