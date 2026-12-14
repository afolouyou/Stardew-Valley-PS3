/* Minimal X11 window for the Linux Vulkan host. Kept in C because Nim's
 * standard library has no Xlib wrapper; mirrors bones_rhi/tools/window_test.c.
 * The caller only needs an opaque Display* and an unsigned long Window to pass
 * to rhiAttachSurface, plus a poll that reports Escape/window-close. */

#include <X11/Xlib.h>
#include <X11/keysym.h>
#include <X11/XKBlib.h>

/* Held-key bitmask shared with linux_main. Bits match the PlayerInput/menu
 * mapping documented there. */
static int g_keys;

static int key_bit(KeySym sym) {
    switch (sym) {
    case XK_Up: return 1 << 0;
    case XK_Down: return 1 << 1;
    case XK_Left: return 1 << 2;
    case XK_Right: return 1 << 3;
    case XK_x: return 1 << 4;
    case XK_c: return 1 << 5;
    case XK_z: return 1 << 6;
    case XK_v: return 1 << 7;
    case XK_q: return 1 << 8;
    case XK_e: return 1 << 9;
    case XK_Return: return 1 << 10;
    case XK_space: return 1 << 11;
    default: return 0;
    }
}

void *sdv_x11_open(int width, int height, const char *title,
                   unsigned long *out_window) {
    Display *display = XOpenDisplay(NULL);
    if (display == NULL)
        return NULL;
    int screen = DefaultScreen(display);
    Window window = XCreateSimpleWindow(
        display, RootWindow(display, screen), 0, 0,
        (unsigned int)width, (unsigned int)height, 0,
        BlackPixel(display, screen), BlackPixel(display, screen));
    XStoreName(display, window, title);
    XSelectInput(display, window,
                 KeyPressMask | KeyReleaseMask | StructureNotifyMask);
    Bool supported = False;
    XkbSetDetectableAutoRepeat(display, True, &supported);
    g_keys = 0;
    XMapWindow(display, window);
    XFlush(display);
    if (out_window != NULL)
        *out_window = (unsigned long)window;
    return display;
}

int sdv_x11_poll(void *display_ptr, unsigned long window_id) {
    Display *display = (Display *)display_ptr;
    if (display == NULL)
        return 1;
    while (XPending(display) > 0) {
        XEvent event;
        XNextEvent(display, &event);
        if (event.type == DestroyNotify)
            return 1;
        if (event.type == KeyPress &&
            XLookupKeysym(&event.xkey, 0) == XK_Escape)
            return 1;
        if (event.type == KeyPress || event.type == KeyRelease) {
            int bit = key_bit(XLookupKeysym(&event.xkey, 0));
            if (bit != 0) {
                if (event.type == KeyPress)
                    g_keys |= bit;
                else
                    g_keys &= ~bit;
            }
        }
    }
    (void)window_id;
    return 0;
}

void sdv_x11_close(void *display_ptr, unsigned long window_id) {
    Display *display = (Display *)display_ptr;
    if (display == NULL)
        return;
    XDestroyWindow(display, (Window)window_id);
    XCloseDisplay(display);
}

/* Current client-area size of the game window. The window manager may have
 * clamped the requested size, and the render target must follow it or present
 * scales the framebuffer. */
void sdv_x11_size(void *display_ptr, unsigned long window_id,
                  int *out_width, int *out_height) {
    Display *display = (Display *)display_ptr;
    XWindowAttributes attributes;

    if (out_width != NULL) *out_width = 0;
    if (out_height != NULL) *out_height = 0;
    if (display == NULL || window_id == 0)
        return;
    if (!XGetWindowAttributes(display, (Window)window_id, &attributes))
        return;
    if (out_width != NULL) *out_width = attributes.width;
    if (out_height != NULL) *out_height = attributes.height;
}

int sdv_x11_keys(void) {
    return g_keys;
}
