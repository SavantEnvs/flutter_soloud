// libFuzzer harness for SoLoud's in-memory loaders: Wav (WAV/MP3/FLAC/Ogg
// sniffing), WavStream, Sfxr parameter files, Monotone songs and the speech
// text parser. The first byte picks the loader; the rest is the file.
#include "soloud.h"
#include "soloud_wav.h"
#include "soloud_wavstream.h"
#include "soloud_sfxr.h"
#include "soloud_monotone.h"
#include "soloud_speech.h"
#include "native_audio_decoder.h"

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

using namespace SoLoud;

// The OS decoder fallback (FFmpeg dlopen'd on Linux) is stubbed to fail, as on a host
// without one, so results do not depend on the machine (same stub as upstream's soloud_wav_load_test).
DecodedAudioData NativeAudioDecoder::decodeFile(const char *) {
  DecodedAudioData r;
  r.errorMessage = "no OS decoder";
  return r;
}
DecodedAudioData NativeAudioDecoder::decodeMemory(const unsigned char *, size_t) {
  DecodedAudioData r;
  r.errorMessage = "no OS decoder";
  return r;
}

static void pull(AudioSource &src) {
  AudioSourceInstance *inst = src.createInstance();
  if (!inst) return;
  float buf[2048];
  for (int i = 0; i < 4; i++) {
    inst->getAudio(buf, 256, 256);
    if (inst->hasEnded()) break;
  }
  delete inst;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  if (size < 2) return -1;
  const unsigned char *body = data + 1;
  const unsigned int len = static_cast<unsigned int>(size - 1);
  switch (data[0] % 5) {
  case 0: {
    Wav w;
    if (w.loadMem(body, len, true, false) != 0) return -1;
    pull(w);
    break;
  }
  case 1: {
    WavStream w;
    if (w.loadMem(body, len, true, false) != 0) return -1;
    pull(w);
    break;
  }
  case 2: {
    Sfxr s;
    std::vector<unsigned char> copy(body, body + len);
    if (s.loadParamsMem(copy.data(), len, true, false) != 0) return -1;
    pull(s);
    break;
  }
  case 3: {
    Monotone m;
    if (m.setParams(4) != 0) return -1;
    if (m.loadMem(body, len, true, false) != 0) return -1;
    pull(m);
    break;
  }
  default: {
    std::string text(reinterpret_cast<const char *>(body), len);  // NUL-terminated by std::string
    Speech sp;
    if (sp.setText(text.c_str()) != 0) return -1;
    pull(sp);
    break;
  }
  }
  return 0;
}
