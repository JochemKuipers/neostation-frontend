#include "my_application.h"

#include <stdlib.h>
#include <string.h>

// Fix for "Xlib is not thread-safe" error in AppImage (X11 path only).
#include <X11/Xlib.h>

static int neoos_wants_wayland() {
  const char *shell_wl = getenv("NEOOS_SHELL_WAYLAND");
  if (shell_wl != nullptr &&
      (strcmp(shell_wl, "1") == 0 || strcmp(shell_wl, "true") == 0)) {
    return 1;
  }
  const char *gdk = getenv("GDK_BACKEND");
  if (gdk != nullptr && strcmp(gdk, "wayland") == 0) {
    return 1;
  }
  return 0;
}

int main(int argc, char **argv) {
  // XInitThreads must run before any other Xlib calls — skip when the
  // Wayland lab path is active (ADR 0011 W0: NEOOS_SHELL_WAYLAND /
  // GDK_BACKEND).
  if (!neoos_wants_wayland()) {
    XInitThreads();
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
