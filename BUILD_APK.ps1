$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$AndroidDir = Join-Path $ProjectRoot 'android'
$ToolRoot = Join-Path $env:LOCALAPPDATA 'VahidNematiBuildTools'
$JdkDir = Join-Path $ToolRoot 'jdk17'
$GradleDir = Join-Path $ToolRoot 'gradle-8.7'
$SdkDir = Join-Path $ToolRoot 'android-sdk'
$DownloadDir = Join-Path $ToolRoot 'downloads'
New-Item -ItemType Directory -Force -Path $ToolRoot, $DownloadDir | Out-Null

function Write-Step([string]$Message) {
    Write-Host "`n================================================" -ForegroundColor DarkCyan
    Write-Host $Message -ForegroundColor Cyan
    Write-Host "================================================" -ForegroundColor DarkCyan
}

function Download-File([string]$Url, [string]$Destination) {
    if (Test-Path $Destination) { Remove-Item $Destination -Force }
    Write-Host "Downloading: $Url" -ForegroundColor Gray
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -Headers @{ 'User-Agent' = 'VahidNemati-APK-Builder/1.0' }
    } catch {
        throw "Download failed. Check internet access and try again. URL: $Url`n$($_.Exception.Message)"
    }
    if (!(Test-Path $Destination) -or (Get-Item $Destination).Length -lt 1000000) {
        throw "Downloaded file is missing or unexpectedly small: $Destination"
    }
}

function Expand-ArchiveToFolder([string]$ZipPath, [string]$Destination) {
    if (Test-Path $Destination) { Remove-Item $Destination -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $Destination -Force
}

try {
    if (!(Test-Path (Join-Path $AndroidDir 'settings.gradle')) -or !(Test-Path (Join-Path $AndroidDir 'app\src\main\assets\index.html'))) {
        throw 'Project files were not found. Extract the entire ZIP first, then run BUILD_APK.bat from the extracted folder.'
    }

    Write-Host 'The build uses official downloads from Eclipse Adoptium, Gradle and Google.' -ForegroundColor Gray
    Write-Host 'First run needs internet and several hundred MB of downloads. Later runs reuse them.' -ForegroundColor Gray

    # 1. JDK 17
    Write-Step 'STEP 1/4 - Checking Java (JDK 17)'
    $ExistingJava = $null
    try {
        $cmd = Get-Command java.exe -ErrorAction SilentlyContinue
        if ($cmd) {
            $v = (& java -version 2>&1 | Out-String)
            if ($v -match '"(17|21)\.') { $ExistingJava = $cmd.Source }
        }
    } catch { }

    if (!(Test-Path (Join-Path $JdkDir 'bin\java.exe'))) {
        if ($ExistingJava) {
            Write-Host 'A compatible Java installation was found. It will be used.' -ForegroundColor Green
            $JdkDir = Split-Path -Parent (Split-Path -Parent $ExistingJava)
        } else {
            $jdkZip = Join-Path $DownloadDir 'temurin-jdk17-windows-x64.zip'
            Download-File 'https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse' $jdkZip
            $jdkExtract = Join-Path $DownloadDir 'jdk-extract'
            Expand-ArchiveToFolder $jdkZip $jdkExtract
            $jdkFound = Get-ChildItem -Path $jdkExtract -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'bin\java.exe') } | Select-Object -First 1
            if (!$jdkFound) { throw 'Could not locate java.exe inside the downloaded JDK archive.' }
            if (Test-Path $JdkDir) { Remove-Item $JdkDir -Recurse -Force }
            Move-Item $jdkFound.FullName $JdkDir
        }
    }
    $env:JAVA_HOME = $JdkDir
    $env:PATH = (Join-Path $JdkDir 'bin') + ';' + $env:PATH
    & (Join-Path $JdkDir 'bin\java.exe') -version
    if ($LASTEXITCODE -ne 0) { throw 'Java could not be started.' }

    # 2. Gradle 8.7
    Write-Step 'STEP 2/4 - Preparing Gradle 8.7'
    $GradleExe = Join-Path $GradleDir 'bin\gradle.bat'
    if (!(Test-Path $GradleExe)) {
        $gradleZip = Join-Path $DownloadDir 'gradle-8.7-bin.zip'
        Download-File 'https://services.gradle.org/distributions/gradle-8.7-bin.zip' $gradleZip
        $gradleExtract = Join-Path $DownloadDir 'gradle-extract'
        Expand-ArchiveToFolder $gradleZip $gradleExtract
        $gradleFound = Get-ChildItem -Path $gradleExtract -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'bin\gradle.bat') } | Select-Object -First 1
        if (!$gradleFound) { throw 'Could not locate gradle.bat inside the Gradle archive.' }
        if (Test-Path $GradleDir) { Remove-Item $GradleDir -Recurse -Force }
        Move-Item $gradleFound.FullName $GradleDir
    }
    & $GradleExe --version | Select-Object -First 8

    # 3. Android SDK command-line tools + platform/build-tools
    Write-Step 'STEP 3/4 - Installing Android SDK components'
    $SdkManager = Join-Path $SdkDir 'cmdline-tools\latest\bin\sdkmanager.bat'
    if (!(Test-Path $SdkManager)) {
        $sdkZip = Join-Path $DownloadDir 'android-commandlinetools-windows.zip'
        Download-File 'https://dl.google.com/android/repository/commandlinetools-win-15859902_latest.zip' $sdkZip
        $expectedHash = '90AE805D20434428BFFCB699C290860F19BB5F66A67E6B330067E3DE801FB04A'
        $actualHash = (Get-FileHash -LiteralPath $sdkZip -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($actualHash -ne $expectedHash) { throw 'Google Android command-line tools checksum did not match. The download will not be used.' }
        $sdkExtract = Join-Path $DownloadDir 'sdk-tools-extract'
        Expand-ArchiveToFolder $sdkZip $sdkExtract
        $cmdToolsSource = Join-Path $sdkExtract 'cmdline-tools'
        if (!(Test-Path $cmdToolsSource)) { throw 'Android command-line tools archive has an unexpected structure.' }
        $latestDir = Join-Path $SdkDir 'cmdline-tools\latest'
        New-Item -ItemType Directory -Force -Path $latestDir | Out-Null
        Copy-Item (Join-Path $cmdToolsSource '*') $latestDir -Recurse -Force
    }
    $env:ANDROID_HOME = $SdkDir
    $env:ANDROID_SDK_ROOT = $SdkDir
    $env:PATH = (Join-Path $SdkDir 'platform-tools') + ';' + $env:PATH

    Write-Host 'Accepting Android SDK licenses...' -ForegroundColor Gray
    $licenseAnswers = (1..40 | ForEach-Object { 'y' }) -join "`n"
    $licenseAnswers | & $SdkManager "--sdk_root=$SdkDir" '--licenses' | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Android SDK license setup failed.' }

    Write-Host 'Downloading Android platform 35, build-tools 35.0.0 and platform-tools...' -ForegroundColor Gray
    & $SdkManager "--sdk_root=$SdkDir" 'platform-tools' 'platforms;android-35' 'build-tools;35.0.0' | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Android SDK component installation failed.' }

    # 4. Build APK
    Write-Step 'STEP 4/4 - Building Vahid Nemati Exchange APK'
    Push-Location $AndroidDir
    try {
        & $GradleExe --no-daemon --stacktrace assembleDebug
        $buildCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($buildCode -ne 0) { throw "Gradle build failed with exit code $buildCode. The full error is shown above." }

    $BuiltApk = Join-Path $AndroidDir 'app\build\outputs\apk\debug\app-debug.apk'
    if (!(Test-Path $BuiltApk)) { throw 'Gradle reported success but the APK file was not found.' }
    $FinalApk = Join-Path $ProjectRoot 'Vahid_Nemati_Exchange_V4.apk'
    Copy-Item $BuiltApk $FinalApk -Force

    Write-Step 'SUCCESS - YOUR APK IS READY'
    Write-Host "APK file: $FinalApk" -ForegroundColor Green
    Write-Host ("File size: {0:N1} MB" -f ((Get-Item $FinalApk).Length / 1MB)) -ForegroundColor Green
    Write-Host 'Copy this APK to your Android phone, open it and choose Install.' -ForegroundColor Green
    Write-Host 'If Android blocks installation, allow installs from this file manager when prompted.' -ForegroundColor Yellow
    Start-Process explorer.exe -ArgumentList "/select,`"$FinalApk`""
    exit 0
}
catch {
    Write-Host "`nBUILD ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Do not delete the folder .build-tools in LocalAppData; it contains downloaded tools and can be reused.' -ForegroundColor Yellow
    exit 1
}
