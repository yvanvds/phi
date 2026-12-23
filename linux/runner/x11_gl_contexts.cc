#include "x11_gl_contexts.h"

#include <gtk/gtk.h>

// On X11, GTK draws with GLX and the Flutter engine with EGL. A thread can hold
// a context of only one of the two. While it holds an EGL context, making a GLX
// context current is an X error (BadAccess), and GDK answers any X error by
// ending the process. The other way round, eglMakeCurrent() fails.
//
// The pinned engine uses EGL on the GTK thread in two places, both in the
// widget that shows a view on X11 (FlViewRendererOpenGL), and gets it wrong in
// both directions:
//
// - realize, when a window opens, compiles the shaders that compose a frame.
// - finalize, after a window closed, deletes those shaders and the last frame.
//
// If the thread holds no context, the engine's EGL context stays current and
// the next GTK paint ends the app. That is so before the first GTK paint, and
// after the window that painted last has closed. If GTK's context is current,
// the engine can't take its own: the new window has no shaders, and the closed
// one's objects are never deleted.
//
// So this wraps both: the thread's contexts are set aside before the engine's
// code runs, and put back after it.
//
// Remove this file once the pinned engine has flutter/flutter#198295, which
// moves this work to the raster thread. See "Toolchain" in
// docs/PROJECT_OVERVIEW.md.

#ifdef GDK_WINDOWING_X11

#include <epoxy/egl.h>
#include <gdk/gdkx.h>

namespace {

// The engine's private widget that shows a view on X11. If the engine renames
// it, nothing is wrapped and the exits are back:
// integration_test/native_windows/window_gl_context_test.dart catches that.
constexpr char kRendererTypeName[] = "FlViewRendererOpenGL";

// The engine's own implementations.
void (*engine_realize)(GtkWidget* widget) = nullptr;
void (*engine_finalize)(GObject* object) = nullptr;

// Sets the thread's current OpenGL context aside for as long as it lives, so
// the engine can use EGL.
class EngineContextScope {
 public:
  EngineContextScope()
      : gdk_context_(gdk_gl_context_get_current()),
        egl_display_(eglGetCurrentDisplay()),
        egl_draw_(eglGetCurrentSurface(EGL_DRAW)),
        egl_read_(eglGetCurrentSurface(EGL_READ)),
        egl_context_(eglGetCurrentContext()) {
    if (gdk_context_ != nullptr) {
      g_object_ref(gdk_context_);
      gdk_gl_context_clear_current();
    }
  }

  ~EngineContextScope() {
    if (egl_context_ != EGL_NO_CONTEXT) {
      // The raster thread, which can be the one to drop the last reference to
      // a closed view. It goes on drawing with the context it had.
      eglMakeCurrent(egl_display_, egl_draw_, egl_read_, egl_context_);
    } else if (eglGetCurrentContext() != EGL_NO_CONTEXT) {
      eglMakeCurrent(eglGetCurrentDisplay(), EGL_NO_SURFACE, EGL_NO_SURFACE,
                     EGL_NO_CONTEXT);
    }

    if (gdk_context_ != nullptr) {
      // Making a context current on a window that is gone is an X error too.
      GdkWindow* window = gdk_gl_context_get_window(gdk_context_);
      if (window != nullptr && !gdk_window_is_destroyed(window)) {
        gdk_gl_context_make_current(gdk_context_);
      }
      g_object_unref(gdk_context_);
    }
  }

  EngineContextScope(const EngineContextScope&) = delete;
  EngineContextScope& operator=(const EngineContextScope&) = delete;

 private:
  GdkGLContext* gdk_context_;
  EGLDisplay egl_display_;
  EGLSurface egl_draw_;
  EGLSurface egl_read_;
  EGLContext egl_context_;
};

void realize(GtkWidget* widget) {
  EngineContextScope scope;
  engine_realize(widget);
}

void finalize(GObject* object) {
  EngineContextScope scope;
  engine_finalize(object);
}

}  // namespace

void x11_gl_contexts_install() {
  if (!GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    return;
  }
  // Known once there is a view. The software renderer uses another widget.
  GType type = g_type_from_name(kRendererTypeName);
  if (type == G_TYPE_INVALID || engine_realize != nullptr) {
    return;
  }

  // The runner doesn't make the other windows, Flutter does, so wrap the
  // functions in the class they all share. It is never unloaded.
  gpointer renderer_class = g_type_class_ref(type);
  GtkWidgetClass* widget_class = GTK_WIDGET_CLASS(renderer_class);
  engine_realize = widget_class->realize;
  widget_class->realize = realize;
  GObjectClass* object_class = G_OBJECT_CLASS(renderer_class);
  engine_finalize = object_class->finalize;
  object_class->finalize = finalize;
}

#else

void x11_gl_contexts_install() {}

#endif  // GDK_WINDOWING_X11
