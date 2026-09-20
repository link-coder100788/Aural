#ifndef AURAL_H
#define AURAL_H

#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

#define AURAL_LAYOUT_TEN 0

#define AURAL_LAYOUT_FIFTEEN 1

#define AURAL_LAYOUT_TWENTY 2

typedef struct AuralClip AuralClip;

typedef struct AuralEngine AuralEngine;

typedef struct AuralSession AuralSession;

typedef struct AuralClipInfo {
  uint32_t sample_rate;
  uint32_t channels;
  uint64_t frames;
} AuralClipInfo;

typedef struct AuralPeak {
  float min;
  float max;
} AuralPeak;

typedef struct AuralLevels {
  float in_l;
  float in_r;
  float out_l;
  float out_r;
} AuralLevels;

typedef struct AuralAudioBuffer {
  uint32_t channels;
  uint32_t byte_size;
  void *data;
} AuralAudioBuffer;

typedef struct AuralAudioBufferList {
  uint32_t count;
  struct AuralAudioBuffer buffers[1];
} AuralAudioBufferList;

void aural_string_free(char *s);

struct AuralClip *aural_clip_load(const char *path, char **error);

void aural_clip_free(struct AuralClip *clip);

struct AuralClipInfo aural_clip_info(const struct AuralClip *clip);

float aural_clip_peak_db(const struct AuralClip *clip);

void aural_clip_peaks(const struct AuralClip *clip, uint32_t buckets, struct AuralPeak *out);

bool aural_clip_save(const struct AuralClip *clip, const char *path, char **error);

struct AuralSession *aural_session_new(uint32_t layout);

struct AuralSession *aural_session_clone(const struct AuralSession *s);

void aural_session_free(struct AuralSession *s);

void aural_session_set_layout(struct AuralSession *s, uint32_t layout);

uint32_t aural_session_band_count(const struct AuralSession *s);

float aural_session_band_freq(const struct AuralSession *s, uint32_t band);

float aural_session_gain(const struct AuralSession *s, uint32_t band);

void aural_session_set_gain(struct AuralSession *s, uint32_t band, float db);

void aural_session_set_preamp(struct AuralSession *s, float db);

void aural_session_set_bypass(struct AuralSession *s, bool bypass);

void aural_session_reset(struct AuralSession *s);

void aural_session_response(const struct AuralSession *s,
                            double sample_rate,
                            const float *freqs,
                            float *out,
                            uint32_t count);

struct AuralClip *aural_session_render(const struct AuralSession *s, const struct AuralClip *clip);

struct AuralEngine *aural_engine_new(const struct AuralSession *session,
                                     double sample_rate,
                                     uint32_t input_stream_offset);

void aural_engine_free(struct AuralEngine *e);

void aural_engine_set_gain(const struct AuralEngine *e, uint32_t band, float db);

void aural_engine_set_preamp(const struct AuralEngine *e, float db);

void aural_engine_set_bypass(const struct AuralEngine *e, bool bypass);

void aural_engine_levels(const struct AuralEngine *e, struct AuralLevels *out);

void aural_engine_process(const struct AuralEngine *engine,
                          const struct AuralAudioBufferList *input,
                          struct AuralAudioBufferList *output);

#endif  /* AURAL_H */
