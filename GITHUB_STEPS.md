# VOXPHONE Android - put it on GitHub and build the APK

Nothing needs to be installed on your PC to get a test APK: GitHub builds it for you (GitHub Actions).
You only need Git and a GitHub account.

## 1. One-time: install Git and sign in to GitHub (PowerShell)
```powershell
winget install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements
```
Close and reopen PowerShell, then:
```powershell
git --version
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

## 2. Create an EMPTY **private** repository on GitHub
Website: github.com -> New repository -> name `voxphone-android` -> **Private**
-> do NOT add a README, .gitignore or licence -> Create.
Copy the repository address, for example `https://github.com/<your-name>/voxphone-android.git`.

> Keep it private: it holds your product code. PJSIP is GPLv2 / commercial; read its licence before you publish publicly.

## 3. Push this folder (PowerShell, from this folder)
```powershell
cd "D:\Claude Folder\DEVELOPMENT\004.VOXPHONE\Voxphone_Android_GitHub"
git init -b main
git add .
git status
```
Check the list printed by `git status`: it must show `.github/workflows/android-apk.yml`, `lib`, `packages`, `tools`
and must NOT show any `.jks`, `.keystore`, `key.properties`, `.env` or passwords. Then:
```powershell
git commit -m "VOXPHONE Android: first upload"
git remote add origin https://github.com/<your-name>/voxphone-android.git
git push -u origin main
```
When Git asks you to sign in, use the browser sign-in window (Git Credential Manager). Never put a password or token
in the repository address or in a file.

## 4. Build the APK on GitHub
1. Open the repository -> **Actions** tab. If GitHub asks, press "I understand my workflows, go ahead and enable them".
2. Choose **Build VOXPHONE Android APK** -> **Run workflow** -> Run.
3. Wait 30 to 60 minutes the first time (it builds the PJSIP engine; later runs reuse it).
4. Open the finished run -> **Artifacts** -> download **voxphone-debug-apk**, unzip it, copy `app-debug.apk` to the phone,
   allow "Install unknown apps", install.
5. Put the SHA-256 checksum that the first run prints for the PJSIP source into `PJ_SHA256` in
   `.github/workflows/android-apk.yml` (remove the leading `#`), commit and push. Later runs then verify the download.

## 5. After a change (daily use)
```powershell
cd "D:\Claude Folder\DEVELOPMENT\004.VOXPHONE\Voxphone_Android_GitHub"
git add .
git commit -m "describe the change"
git push
```
The workflow also starts on every push to `main`.

## 6. If the build fails
Open the failed run -> click the red step -> copy the last 30 lines of its log and send them to me.
The Android SIP engine has never been compiled yet (see README), so the first runs usually need a fix or two.

## 7. Before you give an APK to other people
- Build a **release** APK and sign it with your own keystore. Never commit the keystore or its password; store them
  as GitHub **Secrets** (Settings -> Secrets and variables -> Actions) and keep an offline copy.
- A debug-signed APK is for your own testing only.
