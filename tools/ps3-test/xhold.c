#include <X11/Xlib.h>
#include <X11/keysym.h>
#include <X11/extensions/XTest.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/* Repeated key taps for movement. A single arrow tap reaches the fixed-step
   runtime as one frame, so a held key needs synthetic repeats. */
int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: %s <window-id> <key> <duration-ms> [press-ms] [release-ms]\n", argv[0]);
    return 2;
  }
  Window window = (Window)strtoul(argv[1], NULL, 0);
  const char *key_name = argv[2];
  int duration_ms = atoi(argv[3]);
  int press_ms = argc > 4 ? atoi(argv[4]) : 20;
  int release_ms = argc > 5 ? atoi(argv[5]) : 20;

  Display *dpy = XOpenDisplay(NULL);
  if (!dpy) {
    fprintf(stderr, "cannot open display\n");
    return 1;
  }
  KeySym keysym = XStringToKeysym(key_name);
  KeyCode keycode = XKeysymToKeycode(dpy, keysym);
  if (!keycode) {
    fprintf(stderr, "unknown key: %s\n", key_name);
    return 1;
  }
  XRaiseWindow(dpy, window);
  XSetInputFocus(dpy, window, RevertToParent, CurrentTime);
  XFlush(dpy);
  usleep(80 * 1000);

  for (int elapsed = 0; elapsed < duration_ms;
       elapsed += press_ms + release_ms) {
    XTestFakeKeyEvent(dpy, keycode, True, CurrentTime);
    XFlush(dpy);
    usleep((useconds_t)press_ms * 1000);
    XTestFakeKeyEvent(dpy, keycode, False, CurrentTime);
    XFlush(dpy);
    usleep((useconds_t)release_ms * 1000);
  }
  XCloseDisplay(dpy);
  return 0;
}
