# AEC3 for Apple Silicon. Only the signal path, no JSON parser, CLI or test code.
SOURCES := $(shell find src -name '*.cc' -o -name '*.c' | grep -Ev '(_avx2|_sse2?|_mips|_json|/json)\.cc$$|cpu_features_(linux|android)\.c$$')
OBJECTS := $(addprefix obj/,$(addsuffix .o,$(SOURCES)))
INCLUDES = . api base/rtc_base base base/system_wrappers/include audio_processing absl \
           audio_processing/aec3 audio_processing/resampler audio_processing/logging \
           audio_processing/include audio_processing/utility rtc_base/experiments \
           common_audio common_audio/third_party/ooura/fft_size_128
FLAGS = -O2 -mmacosx-version-min=14.4 -DNDEBUG -DWEBRTC_MAC -DWEBRTC_POSIX -DWEBRTC_HAS_NEON \
        -Wno-deprecated $(addprefix -Isrc/,$(INCLUDES))
../libsufler_aec.a: $(OBJECTS)
	@libtool -static -o $@ $^
obj/%.cc.o: %.cc
	@mkdir -p $(@D)
	@clang++ -std=c++20 $(FLAGS) -c $< -o $@
obj/%.c.o: %.c
	@mkdir -p $(@D)
	@clang $(FLAGS) -c $< -o $@
