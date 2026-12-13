#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct KeplrCoreHandle KeplrCoreHandle;
typedef void (*KeplrEventCallback)(const char* event_name, const char* payload_json, void* user_data);

KeplrCoreHandle* keplr_core_create(void);
void keplr_core_destroy(KeplrCoreHandle* handle);
void keplr_core_set_event_callback(KeplrCoreHandle* handle, KeplrEventCallback cb, void* user_data);
void* keplr_core_mpv_handle(KeplrCoreHandle* handle);

// Direct fast-path playback calls
int keplr_core_load_file(KeplrCoreHandle* handle, const char* path_or_url, const char* title_override, double start_at_sec);
void keplr_core_toggle_pause(KeplrCoreHandle* handle);
void keplr_core_play(KeplrCoreHandle* handle);
void keplr_core_pause(KeplrCoreHandle* handle);
void keplr_core_stop(KeplrCoreHandle* handle);
void keplr_core_seek_abs(KeplrCoreHandle* handle, double seconds);
void keplr_core_seek_rel(KeplrCoreHandle* handle, double delta);
void keplr_core_set_volume(KeplrCoreHandle* handle, int64_t volume);
void keplr_core_toggle_mute(KeplrCoreHandle* handle);

// Unified JSON command dispatcher for all modules
char* keplr_core_invoke(KeplrCoreHandle* handle, const char* method, const char* args_json);
void keplr_free_string(char* ptr);

#ifdef __cplusplus
}
#endif
