/*
 * SDL3 host for the Linux build (replaces the hand-written X11 shim).
 *
 * Owns the native window, the event loop, keyboard and gamepad input, and
 * hot-plug. Input is folded into the same held-key bitmask the X11 shim
 * exposed, so the Nim frame loop does not care which host is compiled in.
 *
 * The Vulkan surface is created with SDL_Vulkan_CreateSurface against the
 * bones_rhi VkInstance passed in by the Nim host (rhiVkInstance). The backend
 * never destroys it: sdv_sdl_close does, after the caller detached the
 * backend surface.
 *
 * Key bits (shared with src/linux_main.nim):
 *   0 Up, 1 Down, 2 Left, 3 Right, 4 Cross(X), 5 Circle(C), 6 Square(Z),
 *   7 Triangle(V), 8 L1(Q), 9 R1(E), 10 Start(Return), 11 Select(Space),
 *   12 L2, 13 R2
 */

#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>
#include <vulkan/vulkan.h>

#include <stdint.h>
#include <stdio.h>

#define SDV_KEY_UP      (1 << 0)
#define SDV_KEY_DOWN    (1 << 1)
#define SDV_KEY_LEFT    (1 << 2)
#define SDV_KEY_RIGHT   (1 << 3)
#define SDV_KEY_CROSS   (1 << 4)
#define SDV_KEY_CIRCLE  (1 << 5)
#define SDV_KEY_SQUARE  (1 << 6)
#define SDV_KEY_TRIANGLE (1 << 7)
#define SDV_KEY_L1      (1 << 8)
#define SDV_KEY_R1      (1 << 9)
#define SDV_KEY_START   (1 << 10)
#define SDV_KEY_SELECT  (1 << 11)
#define SDV_KEY_L2      (1 << 12)
#define SDV_KEY_R2      (1 << 13)

#define SDV_DIR_MASK (SDV_KEY_UP | SDV_KEY_DOWN | SDV_KEY_LEFT | SDV_KEY_RIGHT)
#define SDV_STICK_DEADZONE 0.25f
#define SDV_TRIGGER_THRESHOLD 0.5f

static SDL_Window *g_window;
static SDL_Gamepad *g_pad;
static SDL_JoystickID g_lastPadId; /* remembered for the hot-plug test hook */
static VkSurfaceKHR g_surface;
static VkInstance g_instance;
static int g_keys;      /* buttons, keyboard and D-pad */
static int g_dpad;      /* D-pad only, kept to OR with the stick */
static int g_stick;     /* left stick directions */
static int g_quit;
static int g_width = 1280;
static int g_height = 720;

static int key_bit(SDL_Keycode key) {
    switch (key) {
    case SDLK_UP: return SDV_KEY_UP;
    case SDLK_DOWN: return SDV_KEY_DOWN;
    case SDLK_LEFT: return SDV_KEY_LEFT;
    case SDLK_RIGHT: return SDV_KEY_RIGHT;
    case SDLK_X: return SDV_KEY_CROSS;
    case SDLK_C: return SDV_KEY_CIRCLE;
    case SDLK_Z: return SDV_KEY_SQUARE;
    case SDLK_V: return SDV_KEY_TRIANGLE;
    case SDLK_Q: return SDV_KEY_L1;
    case SDLK_E: return SDV_KEY_R1;
    case SDLK_RETURN: return SDV_KEY_START;
    case SDLK_SPACE: return SDV_KEY_SELECT;
    default: return 0;
    }
}

/* Positional mapping: SDL already names the physical face position, so a
 * Nintendo pad's south button is Cross just like an Xbox A. */
static int button_bit(Uint8 button) {
    switch (button) {
    case SDL_GAMEPAD_BUTTON_SOUTH: return SDV_KEY_CROSS;
    case SDL_GAMEPAD_BUTTON_EAST: return SDV_KEY_CIRCLE;
    case SDL_GAMEPAD_BUTTON_WEST: return SDV_KEY_SQUARE;
    case SDL_GAMEPAD_BUTTON_NORTH: return SDV_KEY_TRIANGLE;
    case SDL_GAMEPAD_BUTTON_LEFT_SHOULDER: return SDV_KEY_L1;
    case SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER: return SDV_KEY_R1;
    case SDL_GAMEPAD_BUTTON_START: return SDV_KEY_START;
    case SDL_GAMEPAD_BUTTON_BACK: return SDV_KEY_SELECT;
    case SDL_GAMEPAD_BUTTON_DPAD_UP: return SDV_KEY_UP;
    case SDL_GAMEPAD_BUTTON_DPAD_DOWN: return SDV_KEY_DOWN;
    case SDL_GAMEPAD_BUTTON_DPAD_LEFT: return SDV_KEY_LEFT;
    case SDL_GAMEPAD_BUTTON_DPAD_RIGHT: return SDV_KEY_RIGHT;
    default: return 0;
    }
}

static void refresh_directions(void) {
    g_keys = (g_keys & ~SDV_DIR_MASK) | ((g_dpad | g_stick) & SDV_DIR_MASK);
}

static void open_pad(SDL_JoystickID id) {
    if (g_pad != NULL) {
        return;
    }
    g_pad = SDL_OpenGamepad(id);
    g_lastPadId = id;
    if (g_pad == NULL) {
        fprintf(stderr, "sdl: SDL_OpenGamepad(%d): %s\n", (int)id,
                SDL_GetError());
        return;
    }
    fprintf(stderr, "sdl: gamepad connected: %s\n",
            SDL_GetGamepadName(g_pad));
}

static void close_pad(void) {
    if (g_pad == NULL) {
        return;
    }
    fprintf(stderr, "sdl: gamepad disconnected\n");
    SDL_CloseGamepad(g_pad);
    g_pad = NULL;
    g_dpad = 0;
    g_stick = 0;
    refresh_directions();
}

static void toggle_fullscreen(void) {
    if (g_window == NULL) {
        return;
    }
    int fullscreen = (SDL_GetWindowFlags(g_window) & SDL_WINDOW_FULLSCREEN) != 0;
    SDL_SetWindowFullscreen(g_window, !fullscreen);
}

int sdv_sdl_open(int width, int height, const char *title) {
    if (!SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMEPAD)) {
        fprintf(stderr, "sdl: SDL_Init: %s\n", SDL_GetError());
        return 0;
    }
    /* A decorated window cannot be larger than the desktop work area, so a
     * request for the screen size would come back shorter (1080 -> 1011 on a
     * panel with a taskbar). Go borderless when the request does not fit, so
     * --size 1920x1080 really renders 1920x1080. */
    SDL_WindowFlags flags = SDL_WINDOW_VULKAN | SDL_WINDOW_RESIZABLE |
                            SDL_WINDOW_HIGH_PIXEL_DENSITY;
    SDL_Rect usable;
    if (SDL_GetDisplayUsableBounds(SDL_GetPrimaryDisplay(), &usable) &&
        (width > usable.w || height > usable.h)) {
        /* Fullscreen is the only way to get the whole 1080 lines: the WM
         * clamps even borderless windows to the work area. */
        fprintf(stderr, "sdl: window %dx%d does not fit %dx%d; fullscreen\n",
                width, height, usable.w, usable.h);
        flags |= SDL_WINDOW_FULLSCREEN;
    }
    g_window = SDL_CreateWindow(title, width, height, flags);
    if (g_window == NULL) {
        fprintf(stderr, "sdl: SDL_CreateWindow: %s\n", SDL_GetError());
        SDL_Quit();
        return 0;
    }
    /* Safety net: the WM can clamp below the usable bounds it reported (a
     * title bar, a panel that resizes). If the real drawable came back
     * smaller than requested, go fullscreen instead of letting present
     * squeeze the framebuffer into it. */
    {
        int w = 0;
        int h = 0;
        SDL_GetWindowSizeInPixels(g_window, &w, &h);
        if (w < width || h < height) {
            fprintf(stderr,
                    "sdl: window %dx%d was clamped to %dx%d; fullscreen\n",
                    width, height, w, h);
            SDL_SetWindowFullscreen(g_window, true);
            SDL_GetWindowSizeInPixels(g_window, &w, &h);
        }
        g_width = w;
        g_height = h;
    }
    fprintf(stderr, "sdl: video driver %s, window %dx%d\n",
            SDL_GetCurrentVideoDriver(), width, height);
    int count = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&count);
    if (ids != NULL) {
        for (int i = 0; i < count; i++) {
            open_pad(ids[i]);
        }
        SDL_free(ids);
    }
    return 1;
}

/* Create the Vulkan surface once the backend instance exists. Returns the
 * surface as uint64 (0 on failure) so the caller can hand it to the backend. */
uint64_t sdv_sdl_create_vk_surface(uint64_t instance_value) {
    VkInstance instance = (VkInstance)(uintptr_t)instance_value;
    if (g_window == NULL) {
        return 0;
    }
    if (g_surface != VK_NULL_HANDLE) {
        return (uint64_t)(uintptr_t)g_surface;
    }
    if (instance == VK_NULL_HANDLE) {
        fprintf(stderr, "sdl: backend has no VkInstance yet\n");
        return 0;
    }
    g_instance = instance;
    if (!SDL_Vulkan_CreateSurface(g_window, instance, NULL, &g_surface)) {
        Uint32 needed = 0;
        char const *const *names = SDL_Vulkan_GetInstanceExtensions(&needed);
        fprintf(stderr,
                "sdl: SDL_Vulkan_CreateSurface: %s (driver %s; the backend "
                "instance must enable the platform surface extension",
                SDL_GetError(), SDL_GetCurrentVideoDriver());
        for (Uint32 i = 0; i < needed; i++) {
            fprintf(stderr, ", %s", names[i]);
        }
        fprintf(stderr, ")\n");
        return 0;
    }
    return (uint64_t)(uintptr_t)g_surface;
}

/* 1 when the process should quit (window closed or Escape). */
int sdv_sdl_poll(void) {
    SDL_Event event;
    while (SDL_PollEvent(&event)) {
        switch (event.type) {
        case SDL_EVENT_QUIT:
            g_quit = 1;
            break;
        case SDL_EVENT_KEY_DOWN:
        case SDL_EVENT_KEY_UP: {
            int bit;
            if (event.key.repeat) {
                break;
            }
            if (event.key.key == SDLK_ESCAPE && event.key.down) {
                g_quit = 1;
            }
            if (event.key.key == SDLK_F11 && event.key.down) {
                toggle_fullscreen();
            }
            bit = key_bit(event.key.key);
            if (bit != 0) {
                if (event.key.down) {
                    g_keys |= bit;
                } else {
                    g_keys &= ~bit;
                }
            }
            break;
        }
        case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
        case SDL_EVENT_GAMEPAD_BUTTON_UP: {
            int bit;
            if (g_pad == NULL ||
                event.gbutton.which !=
                    SDL_GetJoystickID(SDL_GetGamepadJoystick(g_pad))) {
                break;
            }
            bit = button_bit(event.gbutton.button);
            if (bit != 0) {
                int down = event.gbutton.down;
                if (bit & SDV_DIR_MASK) {
                    if (down) {
                        g_dpad |= bit;
                    } else {
                        g_dpad &= ~bit;
                    }
                    refresh_directions();
                } else if (down) {
                    g_keys |= bit;
                } else {
                    g_keys &= ~bit;
                }
            }
            break;
        }
        case SDL_EVENT_GAMEPAD_AXIS_MOTION: {
            float value = (float)event.gaxis.value / 32767.0f;
            if (g_pad == NULL ||
                event.gaxis.which !=
                    SDL_GetJoystickID(SDL_GetGamepadJoystick(g_pad))) {
                break;
            }
            switch (event.gaxis.axis) {
            case SDL_GAMEPAD_AXIS_LEFTX:
                g_stick &= ~(SDV_KEY_LEFT | SDV_KEY_RIGHT);
                if (value <= -SDV_STICK_DEADZONE) {
                    g_stick |= SDV_KEY_LEFT;
                } else if (value >= SDV_STICK_DEADZONE) {
                    g_stick |= SDV_KEY_RIGHT;
                }
                refresh_directions();
                break;
            case SDL_GAMEPAD_AXIS_LEFTY:
                g_stick &= ~(SDV_KEY_UP | SDV_KEY_DOWN);
                if (value <= -SDV_STICK_DEADZONE) {
                    g_stick |= SDV_KEY_UP;
                } else if (value >= SDV_STICK_DEADZONE) {
                    g_stick |= SDV_KEY_DOWN;
                }
                refresh_directions();
                break;
            case SDL_GAMEPAD_AXIS_LEFT_TRIGGER:
                if (value >= SDV_TRIGGER_THRESHOLD) {
                    g_keys |= SDV_KEY_L2;
                } else {
                    g_keys &= ~SDV_KEY_L2;
                }
                break;
            case SDL_GAMEPAD_AXIS_RIGHT_TRIGGER:
                if (value >= SDV_TRIGGER_THRESHOLD) {
                    g_keys |= SDV_KEY_R2;
                } else {
                    g_keys &= ~SDV_KEY_R2;
                }
                break;
            default:
                break;
            }
            break;
        }
        case SDL_EVENT_GAMEPAD_ADDED:
            open_pad(event.gdevice.which);
            break;
        case SDL_EVENT_GAMEPAD_REMOVED:
            if (g_pad != NULL &&
                SDL_GetJoystickID(SDL_GetGamepadJoystick(g_pad)) ==
                    event.gdevice.which) {
                close_pad();
            }
            break;
        case SDL_EVENT_WINDOW_RESIZED:
        case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
            g_width = event.window.data1;
            g_height = event.window.data2;
            break;
        default:
            break;
        }
    }
    return g_quit;
}

/* Test hook: inject a gamepad button event through the normal SDL queue so
 * the host gate exercises the same event -> bitmask path as hardware. Used by
 * the frame-scripted --pad-script runs; never touched by normal play. */
void sdv_sdl_test_pad_button(int button, int down) {
    SDL_Event event;
    SDL_zero(event);
    event.type = down ? SDL_EVENT_GAMEPAD_BUTTON_DOWN
                      : SDL_EVENT_GAMEPAD_BUTTON_UP;
    event.gbutton.which =
        g_pad != NULL ? SDL_GetJoystickID(SDL_GetGamepadJoystick(g_pad)) : 1;
    event.gbutton.button = (Uint8)button;
    event.gbutton.down = down != 0;
    SDL_PushEvent(&event);
}

/* Test hook: inject a gamepad added/removed event for the open pad, so the
 * --pad-script gate can prove the hot-plug path keeps the process alive. */
void sdv_sdl_test_pad_event(int added) {
    SDL_Event event;
    SDL_zero(event);
    event.type = added ? SDL_EVENT_GAMEPAD_ADDED : SDL_EVENT_GAMEPAD_REMOVED;
    event.gdevice.which = g_pad != NULL
        ? SDL_GetJoystickID(SDL_GetGamepadJoystick(g_pad)) : g_lastPadId;
    SDL_PushEvent(&event);
}

int sdv_sdl_keys(void) {
    return g_keys;
}

int sdv_sdl_width(void) {
    return g_width;
}

int sdv_sdl_height(void) {
    return g_height;
}

void sdv_sdl_close(void) {
    close_pad();
    if (g_surface != VK_NULL_HANDLE) {
        if (g_instance != VK_NULL_HANDLE) {
            vkDestroySurfaceKHR(g_instance, g_surface, NULL);
        }
        g_surface = VK_NULL_HANDLE;
    }
    if (g_window != NULL) {
        SDL_DestroyWindow(g_window);
        g_window = NULL;
    }
    SDL_Quit();
}
