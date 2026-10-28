#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* List X11 windows with geometry and title. Used only by the PS3 test
   harness to find RPCS3's game window under XWayland. */
static void walk(Display *dpy, Window root, int depth) {
  Window root_return, parent_return;
  Window *children = NULL;
  unsigned int count = 0;
  if (!XQueryTree(dpy, root, &root_return, &parent_return, &children, &count))
    return;
  for (unsigned int i = 0; i < count; i++) {
    Window w = children[i];
    char *name = NULL;
    if (!XFetchName(dpy, w, &name) || !name) {
      XClassHint hint = {0};
      if (XGetClassHint(dpy, w, &hint)) {
        if (hint.res_name) name = strdup(hint.res_name);
        if (hint.res_name) XFree(hint.res_name);
        if (hint.res_class) XFree(hint.res_class);
      }
    }
    XWindowAttributes attr;
    if (XGetWindowAttributes(dpy, w, &attr)) {
      printf("0x%08lx %dx%d+%d+%d map=%d depth=%d name=%s\n", w,
             attr.width, attr.height, attr.x, attr.y, attr.map_state,
             attr.depth, name ? name : "");
    }
    if (name) XFree(name);
    if (depth < 8) walk(dpy, w, depth + 1);
  }
  if (children) XFree(children);
}

int main(void) {
  Display *dpy = XOpenDisplay(NULL);
  if (!dpy) {
    fprintf(stderr, "cannot open display\n");
    return 1;
  }
  walk(dpy, DefaultRootWindow(dpy), 0);
  XCloseDisplay(dpy);
  return 0;
}
