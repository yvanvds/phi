#ifndef PHI_X11_GL_CONTEXTS_H_
#define PHI_X11_GL_CONTEXTS_H_

/**
 * x11_gl_contexts_install:
 *
 * Keeps the engine's EGL contexts and GTK's GLX contexts apart on the GTK
 * thread, so that opening or closing a native window doesn't end the app
 * (issue #556). Covers every Flutter view of the process, also those in the
 * native windows Flutter opens itself. Does nothing on Wayland.
 *
 * Call it once, after the first #FlView is made and before it is realized.
 */
void x11_gl_contexts_install();

#endif  // PHI_X11_GL_CONTEXTS_H_
