`stream_sample-AAC.aac` (target `metadata_libfuzzer_test`, mode 0): every AAC/AC-3/E-AC-3 stream makes
`StreamDecoder::getWrapperType()` (src/audiobuffer/stream_decoder.cpp:385) read `mWrapper->detectedType`
that the Linux AAC wrapper never initializes -> UBSan "not a valid value for type 'DetectedType'".
Kept out of the seed corpus so it does not mask other defects; the fuzzer rediscovers it.
