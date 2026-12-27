#!/usr/bin/env bash
# The SDK declarations must match those used to compile the app. No phone is required.
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk="${OHOS_NATIVE_HOME:-${DEVECO_SDK_HOME:-}/default/openharmony/native}"
test -r "$sdk/sysroot/usr/include/ohaudio/native_audiorenderer.h" || {
  echo 'Set OHOS_NATIVE_HOME to the native directory in the HarmonyOS SDK.' >&2
  exit 1
}
src=entry/src/main/cpp
mkdir -p .cache/tests
"${CXX:-c++}" -std=c++17 -O2 -Wall -Wextra -Werror -pthread -I"$src" -idirafter "$sdk/sysroot/usr/include" \
  "$src/Effects.cpp" "$src/Pcm.cpp" "$src/Decoder.cpp" tests/native/driver.cpp -o .cache/tests/driver
.cache/tests/driver
