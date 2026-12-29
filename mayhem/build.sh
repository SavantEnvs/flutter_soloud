#!/usr/bin/env bash
# Builds, under /mayhem: two libFuzzer harnesses (+ -standalone reproducers) over the sanitized
# project sources, and the project's own native unit tests with NORMAL flags (run by test.sh).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS
SRC="${SRC:-/mayhem}"
cd "$SRC"

OBJ="$SRC/build/mayhem-obj"          # build/ is gitignored upstream
TESTS="$SRC/build/mayhem-tests"   # cmake build dir of upstream test/CMakeLists.txt
mkdir -p "$OBJ" "$TESTS"

INC=(-I src -I src/soloud/include -I src/soloud/src -I src/soloud/src/audiosource/wav -I src/native_decoder)
CXXFLAGS=(-std=c++17 -w -pthread -O1 -DWITH_NULL "${INC[@]}")
# SanCov on the project code (fuzzer-no-link), unconditionally, plus sanitizers and DWARF<=3.
FUZZ_CC=($SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link)

# ---- 1) project sources, sanitized + instrumented, one object each (idempotent: skip if up to date)
DECODERS=(
  src/audiobuffer/stream_decoder.cpp src/audiobuffer/m4a_metadata.cpp src/audiobuffer/mp3_stream_decoder.cpp
  src/audiobuffer/wav_stream_decoder.cpp src/audiobuffer/aac_stream_decoder.cpp src/audiobuffer/opus_stream_decoder.cpp
  src/audiobuffer/vorbis_stream_decoder.cpp src/audiobuffer/flac_stream_decoder.cpp
  src/audiobuffer/ogg_flac_stream_decoder.cpp src/audiobuffer/aac_stream_decoder_linux.cpp
  src/native_stream/m4a_gapless.cpp src/soloud/src/audiosource/wav/dr_impl.cpp
)
SOLOUD=(
  src/soloud/src/core/*.cpp
  src/soloud/src/audiosource/wav/soloud_wav.cpp src/soloud/src/audiosource/wav/soloud_wavstream.cpp
  src/soloud/src/audiosource/wav/mb_ogg.cpp src/soloud/src/audiosource/wav/dr_impl.cpp
  src/soloud/src/audiosource/sfxr/soloud_sfxr.cpp src/soloud/src/audiosource/monotone/soloud_monotone.cpp
  src/soloud/src/audiosource/speech/*.cpp
  src/audiobuffer/mp3_stream_decoder.cpp src/soloud/src/backend/null/soloud_null.cpp
)
objname() { echo "$OBJ/$(echo "$1" | tr '/' '_').o"; }
export -f objname
export OBJ
declare -a ALL=("${DECODERS[@]}" "${SOLOUD[@]}")
printf '%s\n' "${ALL[@]}" | sort -u | CXXFLAGS_STR="${CXXFLAGS[*]}" FUZZ_STR="${FUZZ_CC[*]}" \
  xargs -P "$MAYHEM_JOBS" -I{} bash -c '
    o="$OBJ/$(echo "{}" | tr / _).o"
    if [ ! -f "$o" ] || [ "{}" -nt "$o" ]; then $CXX $CXXFLAGS_STR $FUZZ_STR -c "{}" -o "$o"; fi'

objs() { for s in "$@"; do objname "$s"; done; }

# LSan off hook + standalone driver (C object so the LLVMFuzzerTestOneInput ref keeps C linkage)
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -o "$OBJ/lsan_off.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OBJ/standalone_main.o"

link() { # name harness-src defines libs... -- objs...
  local name="$1" harness="$2" defs="$3" libs="$4"; shift 4
  local ho="$OBJ/harness_$name.o"
  $CXX "${CXXFLAGS[@]}" $defs $SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -c "$harness" -o "$ho"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$ho" "$@" "$OBJ/lsan_off.o" $libs -ldl -lm -o "$SRC/$name"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "$ho" "$OBJ/standalone_main.o" "$@" "$OBJ/lsan_off.o" $libs -ldl -lm -o "$SRC/$name-standalone"
}

# Upstream's own libFuzzer harness, unmodified. -DMETADATA_LIBFUZZER drops its replay main().
link metadata_libfuzzer_test test/common/metadata_libfuzzer_test.cpp -DMETADATA_LIBFUZZER \
  "-lFLAC -lvorbis -logg -lopus" $(objs "${DECODERS[@]}")
# SoLoud in-memory loaders (Wav, WavStream, Sfxr, Monotone, Speech)
link soloud_loaders mayhem/soloud_loaders/soloud_loaders.cpp "" \
  "-lFLAC -lvorbisfile -lvorbis -logg -lopus" $(objs "${SOLOUD[@]}")

# M4A/MP4 atom parsers only
link m4a_parsers mayhem/m4a_parsers/m4a_parsers.cpp "" "" \
  $(objs src/audiobuffer/m4a_metadata.cpp src/native_stream/m4a_gapless.cpp)

# ---- 2) the project's own native test suite (upstream's test/CMakeLists.txt, as in
# .github/workflows/tests.yaml), NORMAL flags: no sanitizers, no NDEBUG. Run by test.sh with ctest.
# The Xiph dev libraries are the apt ones from the Dockerfile (XIPH_PREFIX=/usr): fully offline.
cmake -S test -B "$TESTS" -DXIPH_PREFIX=/usr -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_C_FLAGS_RELWITHDEBINFO="-O2 -g" -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-O2 -g" \
  ${COVERAGE_FLAGS:+-DCMAKE_C_FLAGS="$COVERAGE_FLAGS" -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS"}
cmake --build "$TESTS" --parallel "$MAYHEM_JOBS"
echo "build.sh done"
