# One-time setup of the Android project files (Gradle, manifest, launcher icons) and the settings VOXPHONE needs.
# Run from anywhere:  powershell -ExecutionPolicy Bypass -File tools\setup_android.ps1     (or: pwsh tools/setup_android.ps1)
# Safe to run again: it only adds what is missing.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
if (-not (Test-Path 'android')) {
  flutter create --platforms=android --project-name voxphone_android --org com.pulse .
  if ($LASTEXITCODE -ne 0) { throw 'flutter create failed' }
}

# --- manifest: permissions and the settings an incoming call needs
$m = 'android/app/src/main/AndroidManifest.xml'
$x = Get-Content $m -Raw
$perms = @(
  'android.permission.INTERNET','android.permission.ACCESS_NETWORK_STATE','android.permission.RECORD_AUDIO',
  'android.permission.MODIFY_AUDIO_SETTINGS','android.permission.BLUETOOTH_CONNECT','android.permission.POST_NOTIFICATIONS',
  'android.permission.FOREGROUND_SERVICE','android.permission.FOREGROUND_SERVICE_MICROPHONE',
  'android.permission.FOREGROUND_SERVICE_SPECIAL_USE','android.permission.WAKE_LOCK','android.permission.USE_FULL_SCREEN_INTENT'
)
$add = ''
foreach ($p in $perms) { if ($x -notmatch [regex]::Escape($p)) { $add += "    <uses-permission android:name=`"$p`"/>`n" } }
if ($add) { $x = $x -replace '(<manifest[^>]*>\s*)', "`$1`n$add" }
# the call screen may appear over the lock screen and wake the phone
if ($x -notmatch 'android:showWhenLocked') { $x = $x -replace '(<activity\s)', '$1android:showWhenLocked="true" android:turnScreenOn="true" ' }
# no unencrypted app data in backups (SIP passwords are kept in the Android Keystore, but history and settings are private too)
if ($x -notmatch 'android:allowBackup') { $x = $x -replace '(<application\s)', '$1android:allowBackup="false" ' }
# the name under the launcher icon
$x = ([regex]'android:label="[^"]*"').Replace($x, 'android:label="Pulse Voxphone"', 1)
Set-Content $m $x -Encoding UTF8

# --- launcher icon: the VOXPHONE logo (prepared icon files in android_res/res replace Flutter's default icon)
if (Test-Path 'android_res/res') { Copy-Item 'android_res/res/*' 'android/app/src/main/res/' -Recurse -Force; Write-Host 'VOXPHONE icon: copied android_res/res into the Android project' } else { Write-Host 'VOXPHONE icon: android_res/res NOT FOUND in the repository - the default Flutter icon will be used' }
Write-Host ('VOXPHONE app name: ' + ([regex]::Match((Get-Content $m -Raw), 'android:label="[^"]*"').Value))


# --- the SIP plugin needs Android 7 (API 24) or newer
foreach ($g in 'android/app/build.gradle.kts', 'android/app/build.gradle') {
  if (Test-Path $g) {
    $t = Get-Content $g -Raw
    $t = $t -replace 'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = 24'
    $t = $t -replace 'minSdkVersion\s+flutter\.minSdkVersion', 'minSdkVersion 24'
    Set-Content $g $t -Encoding UTF8
  }
}

# --- Flutter plugins are built against different Android SDK levels, and one library they share needs level 36 or newer.
# Build every plugin against 36 (a higher compileSdk only allows newer APIs; it does not change which phones can install the app).
foreach ($g in 'android/build.gradle.kts', 'android/build.gradle') {
  if (Test-Path $g) {
    $t = Get-Content $g -Raw
    if ($t -notmatch 'VOXPHONE compileSdk') {
      if ($g.EndsWith('.kts')) {
        $blk = @'
// VOXPHONE compileSdk: build every Flutter plugin against Android 36 or newer
subprojects {
    if (!state.executed) {
        afterEvaluate {
            val ext = extensions.findByName("android")
            ext?.javaClass?.methods
                ?.firstOrNull { it.name == "setCompileSdk" && it.parameterCount == 1 }
                ?.invoke(ext, 36)
        }
    }
}

'@
      } else {
        $blk = @'
// VOXPHONE compileSdk: build every Flutter plugin against Android 36 or newer
subprojects { sub ->
    if (!sub.state.executed) {
        sub.afterEvaluate {
            def ext = sub.extensions.findByName('android')
            if (ext != null) { ext.compileSdk = 36 }
        }
    }
}

'@
      }
      $rx = [regex]'(?m)^subprojects\s*\{'
      if ($rx.IsMatch($t)) { $t = $rx.Replace($t, ($blk + 'subprojects {'), 1) } else { $t = $t + "`n" + $blk }
      Set-Content $g $t -Encoding UTF8
    }
  }
}

# --- signing: the same key for every build, so a new APK installs over the old app (no uninstall, data kept).
# The key comes from GitHub Secrets (VOX_KEYSTORE_FILE and the passwords reach Gradle as environment variables).
# Without a key the build falls back to Android's debug key, which differs on every machine and run.
$g = 'android/app/build.gradle.kts'
if (Test-Path $g) {
  $t = Get-Content $g -Raw
  if ($t -notmatch 'VOXPHONE signing') {
    $sig = @'
    // VOXPHONE signing: one fixed key for every build (see tools/setup_android.ps1)
    signingConfigs {
        create("voxphone") {
            val ksFile = System.getenv("VOX_KEYSTORE_FILE")
            if (!ksFile.isNullOrEmpty()) {
                storeFile = file(ksFile)
                storePassword = System.getenv("VOX_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("VOX_KEY_ALIAS")
                keyPassword = System.getenv("VOX_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        getByName("debug") {
            if (!System.getenv("VOX_KEYSTORE_FILE").isNullOrEmpty()) signingConfig = signingConfigs.getByName("voxphone")
        }
'@
    $rx = [regex]'(?m)^\s*buildTypes\s*\{\s*\r?\n'
    if ($rx.IsMatch($t)) { $t = $rx.Replace($t, ($sig + "`n"), 1); Set-Content $g $t -Encoding UTF8; Write-Host 'VOXPHONE signing: fixed key patched into app/build.gradle.kts' }
    else { Write-Host 'VOXPHONE signing: buildTypes block not found - the debug key stays in use' }
  }
}

# --- release build: faster and lighter than the debug build (debug builds run with extra checks that make the app slow and
# show red framework-assertion screens). Code shrinking stays OFF: the SIP engine (PJSIP) is called from native code by name.
$g = 'android/app/build.gradle.kts'
if (Test-Path $g) {
  $t = Get-Content $g -Raw
  if ($t -notmatch 'VOXPHONE release') {
    $rx = [regex]'(?m)^(\s*)release\s*\{\s*\r?\n'
    if ($rx.IsMatch($t)) {
      $t = $rx.Replace($t, "`$0`$1    // VOXPHONE release: no shrinking or renaming of the SIP engine classes`n`$1    isMinifyEnabled = false`n`$1    isShrinkResources = false`n", 1)
      # with a signing key available (GitHub Secrets) the release build uses it too, otherwise Flutter's default key stays
      $t = $t -replace 'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)', 'signingConfig = if (!System.getenv("VOX_KEYSTORE_FILE").isNullOrEmpty()) signingConfigs.getByName("voxphone") else signingConfigs.getByName("debug")'
      Set-Content $g $t -Encoding UTF8
      Write-Host 'VOXPHONE release: shrinking off, signing hook added'
    } else { Write-Host 'VOXPHONE release: release block not found - defaults stay' }
  }
}

flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed' }
Write-Host 'Done.'
Write-Host '  Screens only (no calls):  flutter run --dart-define=MOCK=true'
Write-Host '  With calls: build PJSIP first (tools/build_pjsip_android.sh, or let GitHub Actions do it), then: flutter build apk --debug --target-platform android-arm64,android-arm'
