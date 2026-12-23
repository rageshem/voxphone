# VOXPHONE for Android

Separate Android version of VOXPHONE. The Windows app in the parent folder is not touched by anything here.
The screens, state and settings are a copy of the Windows app's `lib/` folder, adapted for a phone.

## Status
| Part | State |
|---|---|
| Screens, dialer, start screen, settings, contacts, recents | copied and adapted, plus a Speaker button on the call screen (not compiled yet) |
| SIP engine (register, call, answer, hold, mute, DTMF, transfer, conference, codecs, SRTP) | **written** in Kotlin on PJSIP/pjsua2 (`packages/voxphone_sip/android/.../SipCore.kt`); **never compiled or run yet** |
| Receiving calls with the screen off | **written**: foreground service, incoming-call notification with Answer/Decline, ringtone. Untested |
| Push (FCM) for a phone that was put to sleep by Android | **not possible without a push gateway on the PBX** (VOXCORE has none) |
| TLS | needs PJSIP built with OpenSSL (`OPENSSL_DIR`); the default build has UDP, TCP and SRTP only |

## Get a test APK without installing anything: GitHub Actions
1. Create a **private** GitHub repository and upload the CONTENT of this folder as its root.
   Then create the file `.github/workflows/android-apk.yml` in the repository and paste in the content of
   `github_workflow/android-apk.yml` (GitHub only runs workflows from that exact path).
2. Open the repository's **Actions** tab, choose "Build VOXPHONE Android APK", press **Run workflow**.
3. After 30 to 60 minutes (the first run builds PJSIP) download **voxphone-debug-apk** from the run, unzip it,
   copy `app-debug.apk` to the phone and allow "Install unknown apps".
4. The first run prints the checksum of the PJSIP source. Put it into `PJ_SHA256` in the workflow so later runs verify it.

## Build on your own PC instead
Needs Flutter, Android Studio with SDK + NDK, SWIG 4 and a Linux/WSL shell for the PJSIP step.
1. In WSL or Linux: `export ANDROID_NDK_ROOT=<ndk folder>; bash tools/build_pjsip_android.sh`
   (puts `libpjsua2.so` and the Java classes into the plugin).
2. `powershell -ExecutionPolicy Bypass -File tools\setup_android.ps1` (creates the Android project, adds permissions, sets minSdk 24).
3. `flutter build apk --debug --target-platform android-arm64,android-arm`
   -> `build\app\outputs\flutter-apk\app-debug.apk`

UI only, no PJSIP: `flutter run --dart-define=MOCK=true`.

## First start on the phone
Allow the microphone and notifications when asked. For calls with the screen off also set the battery use of
VOXPHONE to "Unrestricted" (Settings > Apps > VOXPHONE > Battery); many phones stop background apps otherwise.

## Security notes
- Account passwords are kept with `flutter_secure_storage` (Android Keystore) and exist in the engine only inside the PJSIP account
  configuration. They are never logged and never put into events.
- Backups of app data are switched off in the manifest.
- A debug-signed APK is for your own testing only. For a release build sign with your own keystore.
- The foreground service uses the "special use" type: fine for a sideloaded APK, but a Play Store release needs a declared use.
