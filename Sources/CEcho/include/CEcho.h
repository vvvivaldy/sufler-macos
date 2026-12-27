#pragma once
#ifdef __cplusplus
extern "C" {
#endif

typedef struct SuflerEcho SuflerEcho;
SuflerEcho *sufler_echo_create(void);
void sufler_echo_free(SuflerEcho *state);
// Exactly 10 ms of normalized, mono 16 kHz PCM for each argument.
void sufler_echo_process(SuflerEcho *state, const float render[160],
                         const float mic[160], float clean[160]);
#ifdef __cplusplus
}
#endif
