#!/usr/bin/env bash
# Builds PJSIP (pjsua2 with its Java bindings) for Android and puts the results where the plugin expects them:
#   packages/voxphone_sip/android/src/main/jniLibs/<abi>/libpjsua2.so, libc++_shared.so
#   packages/voxphone_sip/android/src/main/java/org/pjsip/pjsua2/*.java
# Needs: Android NDK (ANDROID_NDK_ROOT), SWIG 4.x, make, a C/C++ host compiler, curl, tar, file.
# Options (environment): PJ_VERSION (default 2.16), PJ_SHA256 (checksum of the downloaded source archive, recommended),
#   ABIS (default "arm64-v8a"; "arm64-v8a armeabi-v7a" also builds the 32-bit version), OPENSSL_DIR (a built OpenSSL for the same ABI: enables TLS), WORK (scratch folder).
# Follows https://docs.pjsip.org/en/latest/get-started/android/build_instructions.html
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$(dirname "$HERE")"
MAIN="$APP/packages/voxphone_sip/android/src/main"
PJ_VERSION="${PJ_VERSION:-2.16}"
ABIS="${ABIS:-arm64-v8a}"              # 64-bit phones only (add armeabi-v7a here for old 32-bit phones)
WORK="${WORK:-$APP/build/pjsip}"

die() { echo "ERROR: $*" >&2; exit 1; }
[ -n "${ANDROID_NDK_ROOT:-}" ] && [ -d "$ANDROID_NDK_ROOT" ] || die "set ANDROID_NDK_ROOT to the Android NDK folder"
for t in swig make curl tar file; do command -v "$t" >/dev/null || die "missing tool: $t"; done
swig -version | head -3

mkdir -p "$WORK"; cd "$WORK"
SRC="$WORK/pjproject-$PJ_VERSION"
if [ ! -d "$SRC" ]; then
  curl -fsSL --proto '=https' --tlsv1.2 -o "pj-$PJ_VERSION.tar.gz" "https://github.com/pjsip/pjproject/archive/refs/tags/$PJ_VERSION.tar.gz"
  GOT="$(sha256sum "pj-$PJ_VERSION.tar.gz" | cut -d' ' -f1)"
  echo "pjproject $PJ_VERSION archive sha256: $GOT"
  if [ -n "${PJ_SHA256:-}" ] && [ "$GOT" != "$PJ_SHA256" ]; then rm -f "pj-$PJ_VERSION.tar.gz"; die "checksum of the PJSIP source does not match PJ_SHA256"; fi
  [ -n "${PJ_SHA256:-}" ] || echo "WARNING: PJ_SHA256 is not set, so the source was not verified. Set it to the value printed above once you have checked it."
  tar xzf "pj-$PJ_VERSION.tar.gz"
fi
cd "$SRC"

cat > pjlib/include/pj/config_site.h <<'EOC'
#define PJ_CONFIG_ANDROID 1
#define PJSIP_DONT_SWITCH_TO_TCP 1      /* a request stays on the transport of its account (a hang-up must not get lost) */
#define PJMEDIA_HAS_VIDEO 1             /* video calls: H264 and VP8 from the phone's own MediaCodec, camera through Camera2 */
#include <pj/config_site_sample.h>
EOC

rm -rf "$MAIN/jniLibs" "$MAIN/java/org/pjsip"
mkdir -p "$MAIN/jniLibs" "$MAIN/java/org/pjsip/pjsua2"
SSLARG=""; [ -n "${OPENSSL_DIR:-}" ] && SSLARG="--with-ssl=$OPENSSL_DIR"

for ABI in $ABIS; do
  echo "=== PJSIP for $ABI ==="
  make distclean >/dev/null 2>&1 || true
  (cd pjsip-apps/src/swig && make clean >/dev/null 2>&1 || true)
  # Objects and libraries of the previous ABI must never be reused (the C# binding keeps its pjsua2_wrap.o otherwise,
  # and the linker fails with "incompatible with armelf_linux_eabi").
  find pjsip-apps/src/swig \( -name '*.o' -o -name 'libpjsua2.so' \) -delete
  TARGET_ABI="$ABI" ./configure-android --use-ndk-cflags $SSLARG
  make dep && make clean && make
  # Only the Java binding is needed (the default target also builds the C#/MAUI one, which is not used).
  if (cd pjsip-apps/src/swig && make -n java >/dev/null 2>&1); then
    (cd pjsip-apps/src/swig && TARGET_ABI="$ABI" make java)
  else
    (cd pjsip-apps/src/swig && TARGET_ABI="$ABI" make)
  fi

  LIB="$(find pjsip-apps/src/swig/java/android -name libpjsua2.so -path "*${ABI}*" | head -1)"
  [ -n "$LIB" ] || LIB="$(find pjsip-apps/src/swig/java/android -name libpjsua2.so | head -1)"
  [ -n "$LIB" ] || die "libpjsua2.so was not produced for $ABI"
  case "$ABI" in
    arm64-v8a)   WANT="ARM aarch64";;
    armeabi-v7a) WANT="ARM, EABI5";;
    x86_64)      WANT="x86-64";;
    x86)         WANT="Intel 80386";;
    *) die "unknown ABI $ABI";;
  esac
  file "$LIB" | grep -q "$WANT" || die "$LIB is not a $ABI library: $(file "$LIB")"
  mkdir -p "$MAIN/jniLibs/$ABI"
  cp "$LIB" "$MAIN/jniLibs/$ABI/"
  STL="$(dirname "$LIB")/libc++_shared.so"
  if [ ! -f "$STL" ]; then
    case "$ABI" in arm64-v8a) T=aarch64-linux-android;; armeabi-v7a) T=arm-linux-androideabi;; x86_64) T=x86_64-linux-android;; x86) T=i686-linux-android;; esac
    STL="$(find "$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt" -path "*/sysroot/usr/lib/$T/libc++_shared.so" | head -1)"
  fi
  [ -f "$STL" ] || die "libc++_shared.so not found for $ABI"
  cp "$STL" "$MAIN/jniLibs/$ABI/"
  JAVA="$(find pjsip-apps/src/swig/java/android -type d -path '*org/pjsip/pjsua2' | head -1)"
  [ -n "$JAVA" ] || die "the pjsua2 Java classes were not produced"
  cp "$JAVA"/*.java "$MAIN/java/org/pjsip/pjsua2/"
done
# The Android camera classes that PJSIP calls from C (video capture). They must live in package org.pjsip of the app.
mkdir -p "$MAIN/java/org/pjsip"
for f in PjCamera PjCamera2 PjCameraInfo PjCameraInfo2; do
  cp "$SRC/pjmedia/src/pjmedia-videodev/android/$f.java" "$MAIN/java/org/pjsip/" || die "$f.java not found in the PJSIP source"
done
echo "Done. Native libraries:"; find "$MAIN/jniLibs" -type f -exec ls -l {} \;
echo "Java classes: $(ls "$MAIN/java/org/pjsip/pjsua2" | wc -l) files"
