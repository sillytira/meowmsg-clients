# Generates Android mipmap launcher icons from client/public/logo.jpg and compiles a signed Release MeowMSG.apk
$ErrorActionPreference = 'Stop'

$ProjectRoot = 'C:\MeowMSG'
$AndroidDir  = Join-Path $ProjectRoot 'android'
$ToolsRoot   = Join-Path $env:LOCALAPPDATA 'MeowMSG-Android'
$JdkDir      = Join-Path $ToolsRoot 'jdk17'
$GradleDir   = Join-Path $ToolsRoot 'gradle-8.7'
$SdkRoot     = Join-Path $env:LOCALAPPDATA 'Android\Sdk'

$env:JAVA_HOME        = $JdkDir
$env:ANDROID_HOME     = $SdkRoot
$env:ANDROID_SDK_ROOT = $SdkRoot
$env:PATH             = "$JdkDir\bin;$GradleDir\bin;$SdkRoot\platform-tools;$env:PATH"

# 1. Generate high-res mipmap launcher icons from MeowMSG logo
Add-Type -AssemblyName System.Drawing
$logoPath = Join-Path $ProjectRoot 'client\public\logo.jpg'
$resDir   = Join-Path $AndroidDir 'app\src\main\res'
$sizes    = @{
    'mipmap-mdpi'    = 48
    'mipmap-hdpi'    = 72
    'mipmap-xhdpi'   = 96
    'mipmap-xxhdpi'  = 144
    'mipmap-xxxhdpi' = 192
}

$srcImg = [System.Drawing.Image]::FromFile($logoPath)
foreach ($folder in $sizes.Keys) {
    $sz = $sizes[$folder]
    $outFolder = Join-Path $resDir $folder
    New-Item -ItemType Directory -Path $outFolder -Force | Out-Null

    # Square rounded-corner icon
    $bmpSq = New-Object System.Drawing.Bitmap $sz, $sz
    $g = [System.Drawing.Graphics]::FromImage($bmpSq)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.Clear([System.Drawing.Color]::FromArgb(255, 17, 17, 20))
    $g.DrawImage($srcImg, 0, 0, $sz, $sz)
    $g.Dispose()
    $bmpSq.Save((Join-Path $outFolder 'ic_launcher.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmpSq.Dispose()

    # Circular round icon
    $bmpRd = New-Object System.Drawing.Bitmap $sz, $sz
    $g2 = [System.Drawing.Graphics]::FromImage($bmpRd)
    $g2.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.Clear([System.Drawing.Color]::Transparent)
    $clip = New-Object System.Drawing.Drawing2D.GraphicsPath
    $clip.AddEllipse(0, 0, $sz, $sz)
    $g2.SetClip($clip)
    $g2.DrawImage($srcImg, 0, 0, $sz, $sz)
    $g2.ResetClip()
    $clip.Dispose()
    $g2.Dispose()
    $bmpRd.Save((Join-Path $outFolder 'ic_launcher_round.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmpRd.Dispose()
}
$srcImg.Dispose()
Write-Host '[APK] Generated launcher icons for all densities.'

# 2. Ensure signing keystore exists
$ksPath = Join-Path $AndroidDir 'app\meowmsg-release.jks'
if (-not (Test-Path $ksPath)) {
    Write-Host '[APK] Creating release signing keystore...'
    & "$JdkDir\bin\keytool.exe" -genkeypair -v `
        -keystore $ksPath `
        -alias meowmsg `
        -keyalg RSA -keysize 2048 -validity 10000 `
        -storepass 'MeowMSG#2026!' -keypass 'MeowMSG#2026!' `
        -dname 'CN=MeowMSG, OU=Mobile, O=MeowMSG, L=Local, S=Local, C=US'
}

# 3. Write local.properties for Gradle
$escapedSdk = $SdkRoot.Replace('\', '\\')
Set-Content -Path (Join-Path $AndroidDir 'local.properties') -Value "sdk.dir=$escapedSdk" -Encoding ASCII

# 4. Build signed release APK
Write-Host '[APK] Running Gradle assembleRelease...'
Push-Location $AndroidDir
try {
    & "$GradleDir\bin\gradle.bat" assembleRelease --no-daemon
    if ($LASTEXITCODE -ne 0) {
        throw "Gradle assembleRelease failed with exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

# 5. Copy signed APK to C:\MeowMSG\dist-apk\MeowMSG.apk
$builtApk = Join-Path $AndroidDir 'app\build\outputs\apk\release\app-release.apk'
$distDir  = Join-Path $ProjectRoot 'dist-apk'
New-Item -ItemType Directory -Path $distDir -Force | Out-Null
$finalApk = Join-Path $distDir 'MeowMSG.apk'
Copy-Item $builtApk $finalApk -Force
$sizeMb = [Math]::Round((Get-Item $finalApk).Length / 1MB, 2)
Write-Host "[APK] SUCCESS! Built signed standalone Android APK: $finalApk ($sizeMb MB)"
