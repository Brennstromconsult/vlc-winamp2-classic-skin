#include <libprojectM/projectM.hpp>
#include <cstring>
#include <string>
#include "pm_bridge.h"

static projectM *P(void *p) { return static_cast<projectM *>(p); }

void *pm_create(const char *presetDir, const char *dataDir, int width, int height) {
    projectM::Settings s;
    s.meshX = 48;
    s.meshY = 36;
    s.fps = 60;
    s.textureSize = 1024;
    s.windowWidth = width;
    s.windowHeight = height;
    s.presetURL = presetDir;
    s.datadir = dataDir;
    s.titleFontURL = std::string(dataDir) + "/fonts/Vera.ttf";
    s.menuFontURL = std::string(dataDir) + "/fonts/VeraMono.ttf";
    s.smoothPresetDuration = 3;
    s.presetDuration = 30;
    s.hardcutEnabled = true;
    s.hardcutDuration = 20;
    s.hardcutSensitivity = 2.0f;
    s.beatSensitivity = 1.0f;
    s.aspectCorrection = true;
    s.easterEgg = 1.0f;
    s.shuffleEnabled = true;
    s.softCutRatingsEnabled = false;
    try {
        return new projectM(s, projectM::FLAG_NONE);
    } catch (...) {
        return nullptr;
    }
}
void pm_destroy(void *pm) { delete P(pm); }
void pm_resize(void *pm, int width, int height) { P(pm)->projectM_resetGL(width, height); }
void pm_render(void *pm) { P(pm)->renderFrame(); }
void pm_add_pcm(void *pm, const float *data, int floatCount) { P(pm)->pcm()->addPCMfloat_2ch(data, floatCount); }
void pm_next(void *pm) { P(pm)->selectNext(true); }
void pm_previous(void *pm) { P(pm)->selectPrevious(true); }
void pm_random(void *pm) { P(pm)->selectRandom(true); }
void pm_set_locked(void *pm, int locked) { P(pm)->setPresetLock(locked != 0); }
int pm_is_locked(void *pm) { return P(pm)->isPresetLocked() ? 1 : 0; }
int pm_preset_count(void *pm) { return (int)P(pm)->getPlaylistSize(); }
int pm_preset_name(void *pm, char *buffer, int size) {
    unsigned int index = 0;
    if (size <= 0 || !P(pm)->selectedPresetIndex(index)) return 0;
    std::string name = P(pm)->getPresetName(index);
    strlcpy(buffer, name.c_str(), (size_t)size);
    return 1;
}
