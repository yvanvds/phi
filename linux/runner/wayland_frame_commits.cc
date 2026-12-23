#include "wayland_frame_commits.h"

#include <gtk/gtk.h>

// On Wayland, Flutter draws a view into a subsurface that lies over the GTK
// window (FlViewRendererSubsurface). At the pinned engine that subsurface is
// synchronized: a frame shows at the next commit of the window's own surface.
// To get that commit, the engine asks GTK to redraw the view for every frame.
// GTK then fills a new window-sized image on the CPU, some 11 ms at 2880x1800,
// and all of it is hidden behind the subsurface.
//
// The commit is the only part a frame needs. So this drops the redraw the view
// asks for and commits the window's surface instead, at the point in the frame
// clock's cycle where GDK makes its own commits. GTK still paints the window
// whenever something else asks for it: when it appears, changes size or scale,
// or when the header bar changes. Those requests start at another GdkWindow, so
// they never reach invalidate_cb().
//
// Remove this file once the pinned engine has flutter/flutter#195287, which
// desynchronizes the subsurface. See "Toolchain" in docs/PROJECT_OVERVIEW.md.

#ifdef GDK_WINDOWING_WAYLAND

#include <gdk/gdkwayland.h>
#include <wayland-client.h>

namespace {

// The engine's private widget that shows a view on Wayland. If the engine
// renames it, no view matches and GTK paints every frame again.
constexpr char kRendererTypeName[] = "FlViewRendererSubsurface";

constexpr char kStateKey[] = "phi-wayland-frame-commits";

// Kept on the GdkWindow of a view.
struct ViewState {
  // Wayland object ID of the surface GTK last painted this view on. Zero
  // before the first paint. GTK makes a new surface when a hidden window is
  // shown again, and that one has to be painted first.
  uint32_t painted_surface_id = 0;

  // TRUE if there is a frame to show at the end of the frame clock's cycle.
  gboolean commit_pending = FALSE;
};

ViewState* get_state(GdkWindow* window) {
  return static_cast<ViewState*>(
      g_object_get_data(G_OBJECT(window), kStateKey));
}

// The Wayland surface of the toplevel that holds @window, or nullptr while the
// toplevel is hidden.
wl_surface* get_surface(GdkWindow* window) {
  return gdk_wayland_window_get_wl_surface(gdk_window_get_toplevel(window));
}

uint32_t get_surface_id(wl_surface* surface) {
  return surface == nullptr
             ? 0
             : wl_proxy_get_id(reinterpret_cast<wl_proxy*>(surface));
}

// Called when a redraw of the view itself is asked for, before GDK records it.
void invalidate_cb(GdkWindow* window, cairo_region_t* region) {
  ViewState* state = get_state(window);
  uint32_t surface_id = get_surface_id(get_surface(window));
  if (surface_id == 0 || surface_id != state->painted_surface_id) {
    return;
  }

  const cairo_rectangle_int_t nothing = {0, 0, 0, 0};
  cairo_region_intersect_rectangle(region, &nothing);

  state->commit_pending = TRUE;
  gdk_frame_clock_request_phase(gdk_window_get_frame_clock(window),
                                GDK_FRAME_CLOCK_PHASE_AFTER_PAINT);
}

// Runs after GDK's own handler, so anything GTK painted in this cycle has been
// committed already.
void after_paint_cb(GdkWindow* window) {
  ViewState* state = get_state(window);
  if (!state->commit_pending || gdk_window_is_destroyed(window)) {
    return;
  }
  state->commit_pending = FALSE;

  wl_surface* surface = get_surface(window);
  if (surface != nullptr &&
      get_surface_id(surface) == state->painted_surface_id) {
    wl_surface_commit(surface);
  }
}

gboolean draw_cb(GdkWindow* window) {
  get_state(window)->painted_surface_id = get_surface_id(get_surface(window));
  return FALSE;
}

// Runs for every widget that is realized, once it has its GdkWindow.
gboolean realize_hook(GSignalInvocationHint* hint,
                      guint n_values,
                      const GValue* values,
                      gpointer user_data) {
  GtkWidget* widget = GTK_WIDGET(g_value_get_object(&values[0]));
  if (g_strcmp0(G_OBJECT_TYPE_NAME(widget), kRendererTypeName) != 0) {
    return TRUE;
  }

  GdkWindow* window = gtk_widget_get_window(widget);
  g_object_set_data_full(
      G_OBJECT(window), kStateKey, new ViewState(),
      [](gpointer state) { delete static_cast<ViewState*>(state); });
  g_signal_connect_object(widget, "draw", G_CALLBACK(draw_cb), window,
                          G_CONNECT_SWAPPED);
  g_signal_connect_object(gdk_window_get_frame_clock(window), "after-paint",
                          G_CALLBACK(after_paint_cb), window,
                          G_CONNECT_SWAPPED);
  gdk_window_set_invalidate_handler(window, invalidate_cb);
  return TRUE;
}

}  // namespace

void wayland_frame_commits_install() {
  if (!GDK_IS_WAYLAND_DISPLAY(gdk_display_get_default())) {
    return;
  }
  // The runner doesn't make the other windows, Flutter does, so catch the
  // views as they are realized.
  g_type_class_unref(g_type_class_ref(GTK_TYPE_WIDGET));
  g_signal_add_emission_hook(g_signal_lookup("realize", GTK_TYPE_WIDGET), 0,
                             realize_hook, nullptr, nullptr);
}

#else

void wayland_frame_commits_install() {}

#endif  // GDK_WINDOWING_WAYLAND
