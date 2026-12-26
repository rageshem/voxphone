# One-time: creates the signing key for the VOXPHONE Android app, so every new build installs over the old one.
# Run:  powershell -ExecutionPolicy Bypass -File make_signing_key.ps1
# The key and its password are created on THIS computer only. Nothing is uploaded; you paste four values into GitHub yourself.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:USERPROFILE 'VoxphoneSigning'
$jks = Join-Path $dir 'voxphone.jks'
if (Test-Path $jks) { throw "A key already exists at $jks. Keep using it (a new key would force an uninstall again). Delete it only if you really want a new one." }

function Find-Keytool {
  $c = Get-Command keytool -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  foreach ($root in "$env:ProgramFiles\Eclipse Adoptium", "$env:ProgramFiles\Java", "$env:ProgramFiles\Microsoft", "$env:ProgramFiles\Android\Android Studio\jbr") {
    if (Test-Path $root) {
      $f = Get-ChildItem $root -Recurse -Filter keytool.exe -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($f) { return $f.FullName }
    }
  }
  return $null
}

$kt = Find-Keytool
if (-not $kt) {
  Write-Host 'Java was not found. Installing a small Java (Temurin 17) with winget...'
  winget install --id EclipseAdoptium.Temurin.17.JDK -e --accept-package-agreements --accept-source-agreements
  $kt = Find-Keytool
  if (-not $kt) { throw 'Java was installed but keytool was not found. Close this window, open a new PowerShell and run the script again.' }
}

New-Item -ItemType Directory -Force -Path $dir | Out-Null
# a random 24-character password (letters and digits)
$bytes = New-Object byte[] 24
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'
$pw = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })

& $kt -genkeypair -keystore $jks -alias voxphone -keyalg RSA -keysize 2048 -validity 10000 `
  -storepass $pw -keypass $pw -dname 'CN=VOXPHONE, O=Pulse'
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $jks)) { throw 'The key could not be created.' }

Write-Host ''
Write-Host "The key was created: $jks" -ForegroundColor Green
Write-Host 'Back this file up and save the password below in your password manager. If you lose either, the next update needs an uninstall again.'
Write-Host ''
Write-Host 'In GitHub open: your repository > Settings > Secrets and variables > Actions > New repository secret'
Write-Host 'and add these four secrets, one at a time:'
Write-Host ''
Write-Host '  1) VOX_KEYSTORE_PASSWORD  =  ' -NoNewline; Write-Host $pw -ForegroundColor Yellow
Write-Host '  2) VOX_KEY_PASSWORD       =  ' -NoNewline; Write-Host $pw -ForegroundColor Yellow
Write-Host '  3) VOX_KEY_ALIAS          =  voxphone'
Write-Host '  4) VOX_KEYSTORE_BASE64    =  (the long text, copied to your clipboard when you press Enter below)'
Write-Host ''
Read-Host 'Add secrets 1 to 3 now, then press Enter to copy the long text for secret 4'
[Convert]::ToBase64String([IO.File]::ReadAllBytes($jks)) | Set-Clipboard
Write-Host 'Copied. Paste it as the value of VOX_KEYSTORE_BASE64, then save the secret.' -ForegroundColor Green
Read-Host 'Press Enter when done (this clears the clipboard)'
Set-Clipboard -Value ' '
Write-Host 'Done. Clipboard cleared. The key stays in:' $dir
