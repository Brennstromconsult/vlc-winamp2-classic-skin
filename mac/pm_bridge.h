// A plain C face on libprojectM (C++), the MilkDrop-compatible visualizer, so Swift can drive it.
#ifndef PM_BRIDGE_H
#define PM_BRIDGE_H
#ifdef __cplusplus
extern "C" {
#endif
void *pm_create(const char *presetDir, const char *dataDir, int width, int height);
void pm_destroy(void *pm);
void pm_resize(void *pm, int width, int height);
void pm_render(void *pm);
void pm_add_pcm(void *pm, const float *interleavedStereo, int floatCount);
void pm_next(void *pm);
void pm_previous(void *pm);
void pm_random(void *pm);
void pm_set_locked(void *pm, int locked);
int pm_is_locked(void *pm);
int pm_preset_count(void *pm);
int pm_preset_name(void *pm, char *buffer, int size);
#ifdef __cplusplus
}
#endif
#endif
