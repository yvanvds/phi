#ifndef PHI_WAYLAND_FRAME_COMMITS_H_
#define PHI_WAYLAND_FRAME_COMMITS_H_

/**
 * wayland_frame_commits_install:
 *
 * Shows each Flutter frame without GTK painting the window again (issue #757).
 * Covers every Flutter view of the process, also those in the native windows
 * Flutter opens itself. Does nothing on X11.
 *
 * Call it once, before the first #FlView is realized.
 */
void wayland_frame_commits_install();

#endif  // PHI_WAYLAND_FRAME_COMMITS_H_
