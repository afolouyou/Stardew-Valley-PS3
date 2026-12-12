#ifndef SDV_AUDIO_BRIDGE_H
#define SDV_AUDIO_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

/* Keep these values in sync with the Sfx enum in src/ps3_main.nim. */
typedef enum sdv_sfx_e {
    SDV_SFX_NONE = 0,
    SDV_SFX_HOE,
    SDV_SFX_WATER,
    SDV_SFX_SEEDS,
    SDV_SFX_HARVEST,
    SDV_SFX_PICKUP,
    SDV_SFX_COIN,
    SDV_SFX_DOOR_OPEN,
    SDV_SFX_DOOR_CLOSE,
    SDV_SFX_TOOL_SWAP,
    SDV_SFX_SELECT,
    SDV_SFX_SHIP,
    SDV_SFX_BUS_DOOR,
    SDV_SFX_CANCEL,
    SDV_SFX_GRASS_STEP,
    SDV_SFX_WOOD_STEP,
    SDV_SFX_STONE_STEP,
    SDV_SFX_FOOTSTEP,
    SDV_SFX_GUNSHOT,
    SDV_SFX_BIG_SELECT,
    SDV_SFX_MOUSE_CLICK,
    SDV_SFX_DUCK,
    SDV_SFX_FISH_SLAP,
    SDV_SFX_MOSS_CUT,
    SDV_SFX_COUNT
} sdv_sfx;

/* Loads local WAV files from root (normally /app_home/assets/audio) and starts
 * the cellAudio device. Returns 1 on success; on failure the game keeps
 * running silently. */
int sdv_audio_init(const char *root);
void sdv_audio_shutdown(void);

/* Queues a sound for the audio thread. Safe to call from the game thread. */
void sdv_audio_play(int cue);

/* Starts looping music from assets/audio/music/<name>.mp3, or stops when the
 * name is NULL, empty or "none".  The track is decoded on the game thread and
 * fed to the audio callback through a ring buffer. */
void sdv_audio_music(const char *name);

/* Tops up the music ring. Call once per presentation frame. */
void sdv_audio_update(void);

/* 0.0 .. 1.0.  Master is applied to both SFX and music. */
void sdv_audio_set_master_volume(float volume);
void sdv_audio_set_sfx_volume(float volume);
void sdv_audio_set_music_volume(float volume);
float sdv_audio_get_master_volume(void);
float sdv_audio_get_sfx_volume(void);
float sdv_audio_get_music_volume(void);
int sdv_audio_is_ready(void);

#ifdef __cplusplus
}
#endif

#endif /* SDV_AUDIO_BRIDGE_H */
