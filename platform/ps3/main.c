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

#include "rhi.h"
#ifndef SDV_NO_AUDIO
#include "audio.h"
#endif

#define MAX_BUFFERS 2
/* Owned by bones_rhi (bindings/rhi.h, RHI_MAX_COMMANDS), already included
 * above as "rhi.h". */
#define MAX_COMMANDS RHI_MAX_COMMANDS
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
                     int use_held, int prev_slot, int next_slot, int save,
                     int advance_day, int warp, int craft,
                     int menu, int craft_tab, int secondary,
                     int audio_modifier);
extern int sdv_exit_requested(void);
extern int sdv_intro_active(void);
extern int sdv_frame(RhiCmd *commands, int max_commands);
extern void sdv_music_refresh(void);
extern int sdv_audio_boot(const char *root);
extern int sdv_cue_select(void);
extern void sdv_shutdown(void);
void sdv_log(const char *message);

/* The RSX backend is library code and cannot write the game's boot log, so it
 * calls this weak symbol (defined by rhi_rsx.c as a no-op when absent). */
void rhi_log_line(const char *line)
{
  sdv_log(line);
}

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

static void show_path_probe(RhiCmd *cmds, int width, int height)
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
  (void)cmds; (void)width; (void)height;
}

void sdv_pump(void)
{
  sysUtilCheckCallback();
}

typedef struct {
  int held_up, held_down, held_left, held_right;
  int up_pressed, down_pressed, left_pressed, right_pressed;
  int use, use_held, prev_slot, next_slot, save, advance_day, warp, craft;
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
    /* Held STATE of Cross, not the press edge: the fishing minigame reads
       IsButtonDown (BobberBar.cs:423). */
    out->use_held = (held_digital2 & PAD_CTRL_CROSS) != 0;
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
  const int last_buffer = MAX_BUFFERS - 1;
  /* 320 KiB of command storage: static keeps it off the main thread stack. */
  static RhiCmd commands[MAX_COMMANDS];
  int width = 1280;
  int height = 720;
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

  /* Nim module initialisers: the Session object, the shared tables and the
   * string defaults are created here, not in static storage. Without this call
   * sdv_init dereferences a nil Session (the crash read 0x208 right after
   * "sdv_init begin"). The value-typed globals the host used before happened to
   * survive a zeroed BSS, which is why this went unnoticed until the session
   * moved into a ref object. */
  NimMain();

  sdv_log("main start");
  host_address = memalign(1024 * 1024, HOST_SIZE);
  if (host_address == NULL) {
    fprintf(stderr, "sdv: host allocation failed\n");
    return 1;
  }

  sdv_log("host allocated");
  if (!rhi_init(0, 0, host_address, HOST_SIZE)) {
    fprintf(stderr, "sdv: rsx2d init failed\n");
    free(host_address);
    return 1;
  }

  sdv_log("rsx initialized");
  ioPadInit(7);
  sysUtilRegisterCallback(SYSUTIL_EVENT_SLOT0, on_sysutil_event, NULL);

  if (!rhi_get_resolution(&width, &height) ||
      width == 0 || height == 0) {
    width = 1280;
    height = 720;
  }

  fprintf(stderr, "[sdv] resolution %ux%u\n", width, height);
  /* The boot log is the only trace that survives a console run, so mirror the
   * video mode there: every 1080p claim starts with this line. */
  {
    char resolution_line[64];
    snprintf(resolution_line, sizeof(resolution_line),
             "resolution %dx%d", width, height);
    sdv_log(resolution_line);
  }
  for (int i = 0; i < MAX_BUFFERS; i++) {
    if (!rhi_add_framebuffer(i, width, height)) {
      fprintf(stderr, "sdv: framebuffer %d failed\n", i);
      ioPadEnd();
      rhi_shutdown();
      free(host_address);
      return 1;
    }
  }

  sdv_log("framebuffers added");
  rhi_flip(last_buffer);
  sdv_log("initial flip issued");

  show_path_probe(commands, width, height);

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
      if (!rhi_begin_frame()) {
        sdv_log("init screen aborted: rsx rewind did not drain");
        break;
      }
      rhi_bind_framebuffer(0);
      rhi_clear(fail_color);
      rhi_present(0);
      usleep(16666);
    }
    ioPadEnd();
    rhi_shutdown();
    free(host_address);
    return 1;
  }

  /* Hardware diagnostic: a solid cyan screen proves init finished and the RSX
     presentation works. It runs before the game draws anything, so it also
     separates "init never returned" from "renderer never presented". */
  for (int i = 0; i < 180; i++) {
    sysUtilCheckCallback();
    if (!rhi_begin_frame()) {
      sdv_log("init screen aborted: rsx rewind did not drain");
      break;
    }
    rhi_bind_framebuffer(0);
    rhi_clear(0x00C0C0);
    rhi_present(0);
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
#ifdef SDV_NO_AUDIO
  /* Built without bones_audio/miniaudio): stay silent, no device to open. */
  audio_enabled = 0;
  sdv_log("audio not built (SDV_NO_AUDIO); continuing silent");
#else
  {
    FILE *noaudio = fopen("/dev_hdd0/tmp/sdv-noaudio", "rb");
    if (noaudio != NULL) {
      fclose(noaudio);
      audio_enabled = 0;
      sdv_log("audio disabled by sdv-noaudio");
    }
  }
  if (audio_enabled) {
    if (sdv_audio_boot(audio_root) == 0) {
      fprintf(stderr, "sdv: audio init failed; continuing silent\n");
    } else {
      sdv_music_refresh();
    }
  }
#endif

  if (!rhi_set_presentation_hz(presentation_hz))
    fprintf(stderr, "sdv: presentation rate rejected\n");
  fprintf(stderr, "sdv: ready %ux%u, %d Hz\n", width, height, presentation_hz);

  last_time = sysGetSystemTime();

  /* Hardware freeze instrumentation. The console hangs in ways RPCS3 never
   * reproduces, so keep a low-cost trail in sdv-boot.log: one compact line
   * every 60 frames (fps + heap top) plus the two pathological cases. */
  u64 frame_count = 0;
  u64 fps_start = sysGetSystemTime();
  int overflow_logged = 0;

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
#ifndef SDV_NO_AUDIO
        if (input.up_pressed) {
          ba_set_master_volume(
            ba_get_master_volume() + 0.05f);
          volume_changed = 1;
        }
        if (input.down_pressed) {
          ba_set_master_volume(
            ba_get_master_volume() - 0.05f);
          volume_changed = 1;
        }
        if (input.right_pressed) {
          ba_set_music_volume(
            ba_get_music_volume() + 0.05f);
          volume_changed = 1;
        }
        if (input.left_pressed) {
          ba_set_music_volume(
            ba_get_music_volume() - 0.05f);
          volume_changed = 1;
        }
        if (input.use) {
          ba_set_sfx_volume(
            ba_get_sfx_volume() + 0.05f);
          volume_changed = 1;
        }
        if (input.advance_day) {
          ba_set_sfx_volume(
            ba_get_sfx_volume() - 0.05f);
          volume_changed = 1;
        }
        if (volume_changed) {
          select_chord_used = 1;
          ba_play(sdv_cue_select());
          fprintf(stderr,
                  "[sdv-audio] volume master=%d%% music=%d%% sfx=%d%%\n",
                  (int)(ba_get_master_volume() * 100.0f + 0.5f),
                  (int)(ba_get_music_volume() * 100.0f + 0.5f),
                  (int)(ba_get_sfx_volume() * 100.0f + 0.5f));
        }
#else
        (void)volume_changed;
#endif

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
      if (!rhi_set_presentation_hz(presentation_hz))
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
               input.held_right, pending_use, input.use_held,
               pending_prev, pending_next,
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

#ifndef SDV_NO_AUDIO
    if (audio_enabled)
      ba_update();
#endif

    if (!rhi_begin_frame()) {
      /* The RSX rewind could not drain the previous lap: drawing into the same
       * head would overwrite commands the RSX has not consumed. Skip the frame
       * but keep ticking, so the boot log shows a pattern instead of a hang.
       *
       * Invariant: nothing writes to the FIFO before rhi_begin_frame (pad,
       * sdv_tick and ba_update never touch RSX; only rhi_present flushes), so
       * skipping bind/draw/present here leaves no writer behind. A future
       * mid-frame flush would break that and must handle the abort itself. */
      static unsigned aborted_frames = 0;
      if (aborted_frames < 4 || aborted_frames % 60 == 0) {
        char line[96];
        snprintf(line, sizeof(line), "frame aborted: rsx rewind did not drain (%u)",
                 aborted_frames + 1);
        sdv_log(line);
      }
      aborted_frames++;
      usleep(16666);
      frame_count++;
      continue;
    }
    rhi_bind_framebuffer(current);
    count = sdv_frame(commands, MAX_COMMANDS);
    if (count < 0)
      count = 0;
    if (count > MAX_COMMANDS)
      count = MAX_COMMANDS;
    rhi_clear(0x800080);
    if (rhi_draw(commands, count) < count && !overflow_logged) {
      overflow_logged = 1;
      sdv_log("command overflow: frame truncated");
    }
    {
      /* Vblank/flip hypothesis: a slow or stuck present is the freeze. */
      u64 present_start = sysGetSystemTime();
      int presented = rhi_present(current);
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
      /* The renderer counters tell whether the freeze follows a command burst
       * (dropped > 0 or submitted close to RHI_MAX_COMMANDS) or happens with an idle
       * stream, which points at the FIFO/present side instead. */
      int32_t stats[5] = {0, 0, 0, 0, 0};
      rhi_stats(stats);
      snprintf(line, sizeof(line),
               "frame %llu fps %d.%d heap top: %p cmds %d/%d/%d tex %d",
               (unsigned long long)frame_count, fps10 / 10, fps10 % 10,
               sbrk(0), (int)stats[0], (int)stats[1], (int)stats[2],
               (int)stats[3]);
      sdv_log(line);
      fps_start = now;
    }
  }

#ifndef SDV_NO_AUDIO
  ba_shutdown();
#endif
  sdv_shutdown();
  ioPadEnd();
  sysUtilUnregisterCallback(SYSUTIL_EVENT_SLOT0);
  rhi_shutdown();
  free(host_address);
  fprintf(stderr, "sdv: stopped\n");
  return 0;
}
