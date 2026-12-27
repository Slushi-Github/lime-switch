// lime-switch: NXOpenGLBindings.cpp, Switch override of Lime's OpenGLBindings.cpp.
//
// OpenGL.h is included first with HX_LINUX defined so the SDL_opengl.h branch
// and the dynamic extension loading are selected. HX_LINUX is then undefined
// for the original source, which removes the dlopen("libGL.so.1") path; the
// extensions are resolved through SDL_GL_GetProcAddress instead.

#include <stdlib.h>
#include <string.h>
#include <alloca.h>

#include "limeUpstream/src/graphics/opengl/OpenGL.h"

#ifdef HX_LINUX
#undef HX_LINUX
#endif

#include "limeUpstream/src/graphics/opengl/OpenGLBindings.cpp"
