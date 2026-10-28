#include <X11/Xlib.h>
#include <X11/keysym.h>
#include <X11/extensions/XTest.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/* Send one key tap to a window. RPCS3's default keyboard pad handler maps
   arrows to the d-pad (one-frame taps), X to Cross, Z to Square, etc. */
int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: %s <window-id> <key> [hold-ms [delay-ms]]\n", argv[0]);
    return 2;
  }
  Window window = (Window)strtoul(argv[1], NULL, 0);
  const char *key_name = argv[2];
  int hold_ms = argc > 3 ? atoi(argv[3]) : 60;
  int delay_ms = argc > 4 ? atoi(argv[4]) : 80;

  Display *dpy = XOpenDisplay(NULL);
  if (!dpy) {
    fprintf(stderr, "cannot open display\n");
    return 1;
  }
  KeySym keysym = XStringToKeysym(key_name);
  if (keysym == NoSymbol) {
    fprintf(stderr, "unknown key: %s\n", key_name);
    return 1;
  }
  KeyCode keycode = XKeysymToKeycode(dpy, keysym);
  if (!keycode) {
    fprintf(stderr, "no keycode for: %s\n", key_name);
    return 1;
  }
  XRaiseWindow(dpy, window);
  XSetInputFocus(dpy, window, RevertToParent, CurrentTime);
  XFlush(dpy);
  usleep(80 * 1000);

  XTestFakeKeyEvent(dpy, keycode, True, CurrentTime);
  XFlush(dpy);
  usleep((useconds_t)hold_ms * 1000);
  XTestFakeKeyEvent(dpy, keycode, False, CurrentTime);
  XFlush(dpy);
  usleep((useconds_t)delay_ms * 1000);
  XCloseDisplay(dpy);
  return 0;
}
