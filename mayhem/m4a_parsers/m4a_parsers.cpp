// libFuzzer harness for the portable M4A/MP4 atom parsers: the iTunes-style metadata
// reader and the gapless-playback `moov` reader (resolve() included). These are the
// closest Linux-reachable code to the Android AAC/M4A hardening fixes.
#include "audiobuffer/m4a_metadata.h"
#include "native_stream/m4a_gapless.h"

#include <cstddef>
#include <cstdint>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  if (size < 8) return -1;
  M4aMetadata meta;
  parseM4aMetadata(data, size, meta);
  M4aGaplessInfo info;
  if (parseM4aGaplessMoov(data, size, info)) {
    uint64_t delay = 0, valid = 0;
    info.resolve(44100, delay, valid);
    info.resolve(48000, delay, valid);
  }
  M4aGaplessInfo whole;
  parseM4aGaplessMemory(data, size, whole);
  return 0;
}
