/* Stardew Valley PS3 entry point.
 *
 * This file intentionally only owns platform concerns: RSX/GCM setup, the
 * pad, sysutil events, the external clock and the fixed-step accumulator.
 * Simulation, save handling, scene building and texture upload all live in
 * the Nim core, so the host preview and the PS3 path share their behaviour.
 */
#include <stdio.h>

#include <stdlib.h>
#include <errno.h>
#include <sys/stat.h>
#include <string.h>
#include <malloc.h>
#include <unistd.h>


#include <io/pad.h>
#include <sysutil/sysutil.h>
#include <sys/systime.h>
#include <sys/process.h>

#include "ps3_rsx2d.h"
#include "audio_bridge.h"

#define MAX_BUFFERS 2
#define MAX_COMMANDS 8192
#define HOST_SIZE (16 * 1024 * 1024)

/* The staged toolchain exposes a fixed-size newlib arena through
 * PS3TC_HEAP_SIZE; stock PSL1GHT grows the heap through sysMMapper on demand
 * and has no such macro. Keep the explicit 128 MiB cap only where the
 * toolchain supports it. */
#ifdef PS3TC_HEAP_SIZE
PS3TC_HEAP_SIZE(UINT64_C(128) * 1024 * 1024);
#endif
#define TICK_SECONDS (1.0 / 60.0)
/* RPCS3 can fall to a few frames per second while compiling shaders. Keep
 * the simulation on wall-clock time instead of slowing down: 30 ticks cover
 * a 0.5 s frame, and anything longer is intentionally dropped as a stall. */
#define MAX_FRAME_DELTA 0.5
#define MAX_CATCHUP_STEPS 30

extern void NimMain(void);
extern int sdv_init(int width, int height);
extern const char *sdv_error(void);
extern int sdv_error_stage(void);
extern void sdv_tick(int up, int down, int left, int right, int use,
                     int prev_slot, int next_slot, int save,
                     int advance_day, int warp, int craft,
                     int menu, int craft_tab, int secondary,
                     int audio_modifier);
extern int sdv_exit_requested(void);
extern int sdv_intro_active(void);
extern int sdv_frame(ps3_rsx2d_cmd *commands, int max_commands);
extern void sdv_music_refresh(void);
extern void sdv_shutdown(void);

void sdv_log(const char *message)
{
  fprintf(stderr, "[sdv] %s\n", message);
  fflush(stderr);
  static FILE *tmp_log = NULL;
  static int opened = 0;
  if (!opened) {
    opened = 1;
    tmp_log = fopen("/dev_hdd0/tmp/sdv-boot.log", "w");
  }
  if (tmp_log != NULL) {
    fprintf(tmp_log, "[sdv] %s\n", message);
    fflush(tmp_log);
  }
}

/* Let the main thread service sysutil events while Nim is still loading
 * (save parse, content, texture upload). The system expects the callback to
 * be pumped regularly; RPCS3 only queues events, the console does not. */

/* Boot path probe: the packaged build reported "cannot read /app_home/save.xml"
 * even with both seed files installed, so print which paths the game process
 * can actually see as coloured bars before the game init runs.
 *   1 /app_home/save.xml                      5 /app_home/assets/data/shops.json
 *   2 /dev_hdd0/game/SDVPS3000/USRDIR/save.xml
 *   3 /dev_hdd0/tmp (write test)               4 ./save.xml (relative)
 * green = works, red = fails. */
static int probe_readable(const char *path)
{
  FILE *f = fopen(path, "rb");
  if (f == NULL)
    return 0;
  fclose(f);
  return 1;
}

static int probe_writable(const char *path)
{
  FILE *f = fopen(path, "wb");
  if (f == NULL)
    return 0;
  fclose(f);
  remove(path);
  return 1;
}

static void probe_one(FILE *log, const char *path)
{
  struct stat st;
  errno = 0;
  int sr = stat(path, &st);
  int serr = errno;
  errno = 0;
  FILE *f = fopen(path, "rb");
  int ferr = errno;
  fprintf(log, "%s\n  stat=%d errno=%d size=%lld fread=%s errno=%d\n",
          path, sr, serr, sr == 0 ? (long long)st.st_size : -1LL,
          f != NULL ? "ok" : "fail", ferr);
  if (f != NULL)
    fclose(f);
}

static void show_path_probe(ps3_rsx2d_fb *fb, ps3_rsx2d_cmd *cmds,
                            int width, int height)
{
  FILE *log = fopen("/dev_hdd0/tmp/sdv-probe.log", "w");
  if (log != NULL) {
    char cwd[512];
    fprintf(log, "cwd=%s\n", getcwd(cwd, sizeof(cwd)) ? cwd : "?");
    probe_one(log, "/app_home/save.xml");
    probe_one(log, "/app_home/assets/data/shops.json");
    probe_one(log, "/app_home/EBOOT.BIN");
    probe_one(log, "/dev_hdd0/game/SDVPS3000/USRDIR/save.xml");
    probe_one(log, "/dev_hdd0/game/SDVPS3000/USRDIR/assets/data/shops.json");
    probe_one(log, "/dev_hdd0/game/SDVPS3000/PARAM.SFO");
    probe_one(log, "/dev_hdd0/game/SDVPS3000/USRDIR/EBOOT.BIN");
    probe_one(log, "save.xml");
    FILE *tmp = fopen("/dev_hdd0/tmp/sdv-probe.tmp", "wb");
    fprintf(log, "/dev_hdd0/tmp write=%s\n", tmp != NULL ? "ok" : "fail");
    if (tmp != NULL) fclose(tmp);
    fflush(log);
    fclose(log);
  }
  (void)fb; (void)cmds; (void)width; (void)height;
}

void sdv_pump(void)
{
  sysUtilCheckCallback();
}

typedef struct {
  int held_up, held_down, held_left, held_right;
  int up_pressed, down_pressed, left_pressed, right_pressed;
  int use, prev_slot, next_slot, save, advance_day, warp, craft;
  int menu, craft_tab, secondary;
  int l2_held, select_held, select_released;
  int quit;
} input_state;

static volatile int g_sys_exit;
static volatile int g_sys_menu_open;
static volatile int g_sys_drawing;

static void on_sysutil_event(u64 status, u64 param, void *usrdata)
{
  (void)param;
  (void)usrdata;
  switch (status) {
  case SYSUTIL_EXIT_GAME:
    g_sys_exit = 1;
    break;
  case SYSUTIL_MENU_OPEN:
    g_sys_menu_open = 1;
    break;
  case SYSUTIL_MENU_CLOSE:
    g_sys_menu_open = 0;
    break;
  case SYSUTIL_DRAW_BEGIN:
    g_sys_drawing = 1;
    break;
  case SYSUTIL_DRAW_END:
    g_sys_drawing = 0;
    break;
  default:
    break;
  }
}

static void read_pad(input_state *out)
{
  /* ioPadGetData only fills the structure when the input changed; otherwise
     it zero-fills it and sets len to zero. Keep the last real sample so a
     held d-pad button stays held. The raw button words are also used instead
     of io/pad.h's bitfields, whose GCC layout does not match cellPadData. */
  static u16 held_digital1;
  static u16 held_digital2;
  static u16 previous_digital1;
  static u16 previous_digital2;
  padInfo info;
  padData data;
  int i;

  memset(out, 0, sizeof(*out));
  memset(&info, 0, sizeof(info));
  ioPadGetInfo(&info);

  for (i = 0; i < MAX_PADS; i++) {
    if (!info.status[i])
      continue;
    memset(&data, 0, sizeof(data));
    ioPadGetData(i, &data);
    if (data.len != 0) {
      held_digital1 = data.button[2];
      held_digital2 = data.button[3];
    }

    out->held_up = (held_digital1 & PAD_CTRL_UP) != 0;
    out->held_down = (held_digital1 & PAD_CTRL_DOWN) != 0;
    out->held_left = (held_digital1 & PAD_CTRL_LEFT) != 0;
    out->held_right = (held_digital1 & PAD_CTRL_RIGHT) != 0;
    out->up_pressed = (held_digital1 & PAD_CTRL_UP) != 0 &&
      !(previous_digital1 & PAD_CTRL_UP);
    out->down_pressed = (held_digital1 & PAD_CTRL_DOWN) != 0 &&
      !(previous_digital1 & PAD_CTRL_DOWN);
    out->left_pressed = (held_digital1 & PAD_CTRL_LEFT) != 0 &&
      !(previous_digital1 & PAD_CTRL_LEFT);
    out->right_pressed = (held_digital1 & PAD_CTRL_RIGHT) != 0 &&
      !(previous_digital1 & PAD_CTRL_RIGHT);
    out->l2_held = (held_digital2 & PAD_CTRL_L2) != 0;
    out->select_held = (held_digital1 & PAD_CTRL_SELECT) != 0;
    out->select_released = (held_digital1 & PAD_CTRL_SELECT) == 0 &&
      (previous_digital1 & PAD_CTRL_SELECT) != 0;
    out->use = (held_digital2 & PAD_CTRL_CROSS) != 0 &&
      !(previous_digital2 & PAD_CTRL_CROSS);
    out->prev_slot = (held_digital2 & PAD_CTRL_L1) != 0 &&
      !(previous_digital2 & PAD_CTRL_L1);
    out->next_slot = (held_digital2 & PAD_CTRL_R1) != 0 &&
      !(previous_digital2 & PAD_CTRL_R1);
    /* Circle is the crafting shortcut, matching the console layout's
     * dedicated crafting button. It is a normal control in both profiles. */
    out->craft = (held_digital2 & PAD_CTRL_CIRCLE) != 0 &&
      !(previous_digital2 & PAD_CTRL_CIRCLE);
    /* B3: Square=save, Triangle=advance-day+save and R2=debug location cycle
     * are development affordances, not shipped controls. They are compiled in
     * only under -DSDV_DEBUG (tools/build_ps3.sh --debug). Release builds use
     * Square as the inventory secondary click and Triangle as the vanilla
     * crafting-tab shortcut (Game1.cs:13402-13408).
     *
     * Start opens the GameMenu now (vanilla Game1.cs:13384-13399); quitting
     * moved to the GameMenu's Exit tab, which asks Nim through
     * sdv_exit_requested(). */
#ifdef SDV_DEBUG
    out->save = (held_digital2 & PAD_CTRL_SQUARE) != 0 &&
      !(previous_digital2 & PAD_CTRL_SQUARE);
    out->advance_day = (held_digital2 & PAD_CTRL_TRIANGLE) != 0 &&
      !(previous_digital2 & PAD_CTRL_TRIANGLE);
    out->warp = (held_digital2 & PAD_CTRL_R2) != 0 &&
      !(previous_digital2 & PAD_CTRL_R2);
#else
    out->secondary = (held_digital2 & PAD_CTRL_SQUARE) != 0 &&
      !(previous_digital2 & PAD_CTRL_SQUARE);
    out->craft_tab = (held_digital2 & PAD_CTRL_TRIANGLE) != 0 &&
      !(previous_digital2 & PAD_CTRL_TRIANGLE);
#endif
    out->menu = (held_digital1 & PAD_CTRL_START) != 0 &&
      !(previous_digital1 & PAD_CTRL_START);
    previous_digital1 = held_digital1;
    previous_digital2 = held_digital2;
    return;
  }

  held_digital1 = held_digital2 = 0;
  previous_digital1 = previous_digital2 = 0;
}

int main(void)
{
  void *host_address;
  ps3_rsx2d_fb framebuffers[MAX_BUFFERS];
  /* 320 KiB of command storage: static keeps it off the main thread stack. */
  static ps3_rsx2d_cmd commands[MAX_COMMANDS];
  uint16_t width = 1280;
  uint16_t height = 720;
  int current = 0;
  int quit = 0;
  int presentation_hz = 60;
  int pending_use = 0, pending_prev = 0, pending_next = 0;
  int pending_save = 0, pending_day = 0, pending_warp = 0;
  int pending_craft = 0;
  int pending_menu = 0, pending_craft_tab = 0, pending_secondary = 0;
  int pending_presentation = 0;
  int select_chord_used = 0;
  double accumulator = 0.0;
  u64 last_time;

  input_state input;

  sdv_log("main start");
  host_address = memalign(1024 * 1024, HOST_SIZE);
  if (host_address == NULL) {
    fprintf(stderr, "sdv: host allocation failed\n");
    return 1;
  }

  sdv_log("host allocated");
  if (!ps3_rsx2d_init(host_address, HOST_SIZE)) {
    fprintf(stderr, "sdv: rsx2d init failed\n");
    free(host_address);
    return 1;
  }

  sdv_log("rsx initialized");
  ioPadInit(7);
  sysUtilRegisterCallback(SYSUTIL_EVENT_SLOT0, on_sysutil_event, NULL);

  if (!ps3_rsx2d_get_resolution(&width, &height) ||
      width == 0 || height == 0) {
    width = 1280;
    height = 720;
  }

  fprintf(stderr, "[sdv] resolution %ux%u\n", width, height);
  for (int i = 0; i < MAX_BUFFERS; i++) {
    if (!ps3_rsx2d_add_framebuffer(&framebuffers[i], width, height, i)) {
      fprintf(stderr, "sdv: framebuffer %d failed\n", i);
      ioPadEnd();
      ps3_rsx2d_shutdown();
      free(host_address);
      return 1;
    }
  }

  sdv_log("framebuffers added");
  ps3_rsx2d_flip(MAX_BUFFERS - 1);
  sdv_log("initial flip issued");

  show_path_probe(&framebuffers[0], commands, width, height);

  if (!sdv_init(width, height)) {
    fprintf(stderr, "sdv: init failed: %s\n", sdv_error());
    {
      char failure[512];
      snprintf(failure, sizeof(failure), "init failed: %s", sdv_error());
      sdv_log(failure);
    }
    /* Hardware has no visible stderr: hold a coloured screen for ten seconds
       so a failed init is distinguishable from a crash before the first frame.
       red = save unreadable, green = asset/view error, blue = exception,
       magenta = unknown stage. */
    unsigned int fail_color = 0xC000C0;
    switch (sdv_error_stage()) {
    case 1: fail_color = 0xC00000; break;
    case 2: fail_color = 0x00C000; break;
    case 3: fail_color = 0x0000C0; break;
    case 4: fail_color = 0xC0C000; break;
    default: break;
    }
    for (int i = 0; i < 600; i++) {
      sysUtilCheckCallback();
      ps3_rsx2d_begin_frame();
      ps3_rsx2d_bind_framebuffer(&framebuffers[0]);
      ps3_rsx2d_clear(fail_color);
      ps3_rsx2d_present(framebuffers[0].id);
      usleep(16666);
    }
    ioPadEnd();
    ps3_rsx2d_shutdown();
    free(host_address);
    return 1;
  }

  /* Hardware diagnostic: a solid cyan screen proves init finished and the RSX
     presentation works. It runs before the game draws anything, so it also
     separates "init never returned" from "renderer never presented". */
  for (int i = 0; i < 180; i++) {
    sysUtilCheckCallback();
    ps3_rsx2d_begin_frame();
    ps3_rsx2d_bind_framebuffer(&framebuffers[0]);
    ps3_rsx2d_clear(0x00C0C0);
    ps3_rsx2d_present(framebuffers[0].id);
    usleep(16666);
  }

  /* Keep the initial map/texture load free of the SFX heap.  After the view
     exists, start audio and ask Nim to select the first music track. */
  char audio_root[512] = "/app_home/assets/audio";
  {
    const char *roots[2] = {"/app_home", "/dev_hdd0/game/SDVPS3000/USRDIR"};
    for (int i = 0; i < 2; i++) {
      char candidate[512];
      snprintf(candidate, sizeof(candidate), "%s/assets/audio", roots[i]);
      FILE *probe = fopen(candidate, "rb");
      if (probe != NULL) {
        fclose(probe);
        snprintf(audio_root, sizeof(audio_root), "%s", candidate);
        break;
      }
    }
  }
  /* Diagnosis switch: a file at /dev_hdd0/tmp/sdv-noaudio boots without the
     audio backend. The miniaudio cellAudio path can stall the main thread on
     real hardware (freezing the XMB button too) while RPCS3 never does. */
  static int audio_enabled = 1;
  {
    FILE *noaudio = fopen("/dev_hdd0/tmp/sdv-noaudio", "rb");
    if (noaudio != NULL) {
      fclose(noaudio);
      audio_enabled = 0;
      sdv_log("audio disabled by sdv-noaudio");
    }
  }
  if (audio_enabled) {
    if (sdv_audio_init(audio_root) == 0) {
      fprintf(stderr, "sdv: audio init failed; continuing silent\n");
    } else {
      sdv_music_refresh();
    }
  }

  if (!ps3_rsx2d_set_presentation_hz(presentation_hz))
    fprintf(stderr, "sdv: presentation rate rejected\n");
  fprintf(stderr, "sdv: ready %ux%u, %d Hz\n", width, height, presentation_hz);

  last_time = sysGetSystemTime();

  /* Hardware freeze instrumentation. The console hangs in ways RPCS3 never
   * reproduces, so keep a low-cost trail in sdv-boot.log: one compact line
   * every 60 frames (fps + heap top) plus the two pathological cases. */
  u64 frame_count = 0;
  u64 fps_start = sysGetSystemTime();

  while (!quit) {
    int steps = 0;
    int count;
    double elapsed;

    sysUtilCheckCallback();
    read_pad(&input);

    quit = input.quit || g_sys_exit || sdv_exit_requested();
    if (quit)
      break;

    {
      /* L2+Cross during the splash is the logo poke, not a volume chord: let
       * the press through to sdv_tick and leave the mixer alone. */
      int intro_poke = sdv_intro_active() && input.l2_held && input.use;
      int volume_chord = (input.l2_held || input.select_held) && !intro_poke;
      int volume_changed = 0;

      if (volume_chord) {
        if (input.up_pressed) {
          sdv_audio_set_master_volume(
            sdv_audio_get_master_volume() + 0.05f);
          volume_changed = 1;
        }
        if (input.down_pressed) {
          sdv_audio_set_master_volume(
            sdv_audio_get_master_volume() - 0.05f);
          volume_changed = 1;
        }
        if (input.right_pressed) {
          sdv_audio_set_music_volume(
            sdv_audio_get_music_volume() + 0.05f);
          volume_changed = 1;
        }
        if (input.left_pressed) {
          sdv_audio_set_music_volume(
            sdv_audio_get_music_volume() - 0.05f);
          volume_changed = 1;
        }
        if (input.use) {
          sdv_audio_set_sfx_volume(
            sdv_audio_get_sfx_volume() + 0.05f);
          volume_changed = 1;
        }
        if (input.advance_day) {
          sdv_audio_set_sfx_volume(
            sdv_audio_get_sfx_volume() - 0.05f);
          volume_changed = 1;
        }
        if (volume_changed) {
          select_chord_used = 1;
          sdv_audio_play(SDV_SFX_SELECT);
          fprintf(stderr,
                  "[sdv-audio] volume master=%d%% music=%d%% sfx=%d%%\n",
                  (int)(sdv_audio_get_master_volume() * 100.0f + 0.5f),
                  (int)(sdv_audio_get_music_volume() * 100.0f + 0.5f),
                  (int)(sdv_audio_get_sfx_volume() * 100.0f + 0.5f));
        }

        /* The modifier freezes gameplay and consumes its buttons. */
        pending_use = pending_prev = pending_next = 0;
        pending_save = pending_day = pending_warp = 0;
        pending_craft = 0;
        pending_menu = pending_craft_tab = pending_secondary = 0;
        input.held_up = input.held_down = 0;
        input.held_left = input.held_right = 0;
        input.use = input.prev_slot = input.next_slot = 0;
        input.save = input.advance_day = input.warp = 0;
        input.craft = 0;
        input.menu = input.craft_tab = input.secondary = 0;
      } else {
        pending_use |= input.use;
        pending_prev |= input.prev_slot;
        pending_next |= input.next_slot;
        pending_save |= input.save;
        pending_day |= input.advance_day;
        pending_warp |= input.warp;
        pending_craft |= input.craft;
        pending_menu |= input.menu;
        pending_craft_tab |= input.craft_tab;
        pending_secondary |= input.secondary;
      }

      if (input.select_released && !input.l2_held) {
        if (!select_chord_used)
          pending_presentation = 1;
        select_chord_used = 0;
      }
    }

    if (pending_presentation) {
      presentation_hz = presentation_hz == 60 ? 30 : 60;
      if (!ps3_rsx2d_set_presentation_hz(presentation_hz))
        fprintf(stderr, "sdv: presentation switch failed\n");
      else
        fprintf(stderr, "sdv: presentation %d Hz\n", presentation_hz);
      pending_presentation = 0;
    }

    {
      u64 now = sysGetSystemTime();
      elapsed = (double)(now - last_time) / 1000000.0;
      last_time = now;
      if (elapsed > 1.0) {
        /* Watchdog: a frozen thread leaves this as the last timestamp. */
        char stall[64];
        snprintf(stall, sizeof(stall), "stall %dms", (int)(elapsed * 1000.0));
        sdv_log(stall);
      }
    }
    if (elapsed < 0.0)
      elapsed = 0.0;
    if (elapsed > MAX_FRAME_DELTA)
      elapsed = MAX_FRAME_DELTA;
    accumulator += elapsed;

    while (accumulator >= TICK_SECONDS && steps < MAX_CATCHUP_STEPS) {
      sdv_tick(input.held_up, input.held_down, input.held_left,
               input.held_right, pending_use, pending_prev, pending_next,
               pending_save, pending_day, pending_warp, pending_craft,
               pending_menu, pending_craft_tab, pending_secondary,
               input.l2_held || input.select_held);
      pending_use = pending_prev = pending_next = 0;
      pending_save = pending_day = pending_warp = 0;
      pending_craft = 0;
      pending_menu = pending_craft_tab = pending_secondary = 0;
      accumulator -= TICK_SECONDS;
      steps++;
    }

    if (audio_enabled)
      sdv_audio_update();

    ps3_rsx2d_begin_frame();
    ps3_rsx2d_bind_framebuffer(&framebuffers[current]);
    count = sdv_frame(commands, MAX_COMMANDS);
    if (count < 0)
      count = 0;
    if (count > MAX_COMMANDS)
      count = MAX_COMMANDS;
    ps3_rsx2d_clear(0x800080);
    ps3_rsx2d_draw(commands, count);
    {
      /* Vblank/flip hypothesis: a slow or stuck present is the freeze. */
      u64 present_start = sysGetSystemTime();
      int presented = ps3_rsx2d_present(framebuffers[current].id);
      u64 present_ms = (sysGetSystemTime() - present_start) / 1000;
      if (!presented) {
        fprintf(stderr, "sdv: present failed\n");
        break;
      }
      if (present_ms > 200) {
        char slow[64];
        snprintf(slow, sizeof(slow), "present slow %dms", (int)present_ms);
        sdv_log(slow);
      }
    }
    current = (current + 1) % MAX_BUFFERS;

    frame_count++;
    if (frame_count % 60 == 0) {
      u64 now = sysGetSystemTime();
      double secs = (double)(now - fps_start) / 1000000.0;
      int fps10 = secs > 0.0 ? (int)(600.0 / secs + 0.5) : 0;
      char line[128];
      /* sbrk(0) is the heap top: if it climbs with the freeze, it is the heap
       * colliding with the RSX host arena, not presentation. */
      snprintf(line, sizeof(line), "frame %llu fps %d.%d heap top: %p",
               (unsigned long long)frame_count, fps10 / 10, fps10 % 10,
               sbrk(0));
      sdv_log(line);
      fps_start = now;
    }
  }

  sdv_audio_shutdown();
  sdv_shutdown();
  ioPadEnd();
  sysUtilUnregisterCallback(SYSUTIL_EVENT_SLOT0);
  ps3_rsx2d_shutdown();
  free(host_address);
  fprintf(stderr, "sdv: stopped\n");
  return 0;
}
