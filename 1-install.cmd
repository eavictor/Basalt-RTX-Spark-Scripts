@echo off
rem --- Re-run this script in a fresh cmd that starts in UTF-8 (code page 65001).
rem --- Switching code page mid-file makes cmd misread the Chinese lines below.
rem --- Keep everything up to :main pure ASCII.
if defined BASALT_UTF8 goto :main
set "BASALT_OLDCP="
for /f "tokens=2 delims=:." %%C in ('chcp') do set /a "BASALT_OLDCP=%%C" 2>nul
set "BASALT_UTF8=1"
chcp 65001 >nul
cmd /d /c ""%~f0" %*"
set "BASALT_RC=%ERRORLEVEL%"
if defined BASALT_OLDCP chcp %BASALT_OLDCP% >nul
set "BASALT_UTF8="
exit /b %BASALT_RC%
:main
setlocal EnableExtensions
title Basalt - 安裝 / 更新

rem ============================================================
rem  1-install.cmd
rem  下載最新的 Basalt release，解壓到本資料夾的 basalt\，
rem  建立 Python 環境，安裝 FFmpeg (影片輸入用)，沒有 cuBLAS 13 就自動
rem  下載到 cuda\bin，並把 basalt\bin、ffmpeg\bin、cuda\bin 加入使用者 PATH。
rem  用法: 1-install.cmd          (已是最新版就跳過下載)
rem        1-install.cmd /force   (強制重新安裝)
rem ============================================================

set "REPO=jesdga95/basalt"
set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "BASALT_DIR=%ROOT%\basalt"
set "BIN_DIR=%BASALT_DIR%\bin"
rem FFmpeg: BtbN 的 shared build。Windows ARM64 版要 9.x 才有 NVDEC (GPU 解碼)。
rem Basalt 支援 FFmpeg 6~9，9.x 的主要 DLL 是 avformat-63.dll。
set "FF_SERIES=9.1"
set "FF_DLL=avformat-63.dll"
set "FF_DIR=%ROOT%\ffmpeg"
set "FORCE=0"
if /i "%~1"=="/force" set "FORCE=1"
if /i "%~1"=="--force" set "FORCE=1"

where curl.exe >nul 2>&1 || (echo [錯誤] 找不到 curl.exe，需要 Windows 10 1803 以上。& goto :fail)
where tar.exe  >nul 2>&1 || (echo [錯誤] 找不到 tar.exe，需要 Windows 10 1803 以上。& goto :fail)

rem ---------- 1. 判斷 CPU 架構 ----------
set "CPU=%PROCESSOR_ARCHITECTURE%"
if defined PROCESSOR_ARCHITEW6432 set "CPU=%PROCESSOR_ARCHITEW6432%"
set "ARCH="
if /i "%CPU%"=="ARM64" set "ARCH=arm64"
if /i "%CPU%"=="AMD64" set "ARCH=x64"
if not defined ARCH (
    echo [錯誤] 不支援的 CPU 架構: %CPU% ^(只支援 x64 與 ARM64^)
    goto :fail
)
echo [資訊] 偵測到 Windows %ARCH%

rem ---------- 2. 查詢最新版本 ----------
echo [資訊] 查詢 %REPO% 最新版本...
set "LATEST_URL="
for /f "delims=" %%U in ('curl.exe -sIL -o NUL -w "%%{url_effective}" "https://github.com/%REPO%/releases/latest"') do set "LATEST_URL=%%U"
if not defined LATEST_URL (echo [錯誤] 無法連線到 GitHub。& goto :fail)
set "TAG="
for %%T in ("%LATEST_URL:/=" "%") do set "TAG=%%~T"
if not "%TAG:~0,1%"=="v" (
    echo [錯誤] 無法取得版本號，GitHub 回傳: %LATEST_URL%
    goto :fail
)
echo [資訊] 最新版本: %TAG%

set "INSTALLED="
if exist "%BASALT_DIR%\VERSION.txt" set /p INSTALLED=<"%BASALT_DIR%\VERSION.txt"
if "%FORCE%"=="0" if "%INSTALLED%"=="%TAG%-windows-%ARCH%" if exist "%BIN_DIR%\basalt.exe" (
    echo [資訊] 已安裝 %TAG% ^(%ARCH%^)，跳過下載。要重裝請執行: 1-install.cmd /force
    goto :venv
)

rem ---------- 3. 下載並解壓 ----------
rem 要換掉 basalt\ 之前，先確定沒有程式在用它 (伺服器會鎖住 basalt.exe 和 .venv 的 python.exe)。
rem 在下載前就檢查，才不會刪到一半。
set "BUSY=0"
if exist "%BASALT_DIR%" for /f %%N in ('powershell -NoProfile -Command "$d=(Resolve-Path -LiteralPath '%BASALT_DIR%').Path + '\'; @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($d, [StringComparison]::OrdinalIgnoreCase) }).Count" ^<NUL') do set "BUSY=%%N"
if not "%BUSY%"=="0" (
    echo [錯誤] basalt 正在執行，更新前請先關掉 3-start 的視窗 ^(或桌面捷徑開的視窗^)，再執行一次 1-install.cmd。
    echo        沒有刪除或變更任何東西。
    goto :fail
)
set "ASSET=basalt-%TAG%-windows-%ARCH%.zip"
set "DL_URL=https://github.com/%REPO%/releases/download/%TAG%/%ASSET%"
set "WORK=%TEMP%\basalt-install-%RANDOM%%RANDOM%"
mkdir "%WORK%\x" || goto :fail

echo [資訊] 下載 %ASSET% ...
curl.exe -fL --retry 3 -o "%WORK%\%ASSET%" "%DL_URL%"
if errorlevel 1 (echo [錯誤] 下載失敗: %DL_URL% & goto :cleanfail)

echo [資訊] 解壓縮...
tar.exe -xf "%WORK%\%ASSET%" -C "%WORK%\x"
if errorlevel 1 (echo [錯誤] 解壓縮失敗。& goto :cleanfail)

rem zip 內通常有一層 basalt-vX.Y.Z-windows-xxx\ 資料夾
set "SRC="
if exist "%WORK%\x\bin\basalt.exe" set "SRC=%WORK%\x"
if not defined SRC for /d %%D in ("%WORK%\x\*") do if exist "%%D\bin\basalt.exe" set "SRC=%%D"
if not defined SRC (echo [錯誤] 壓縮檔裡找不到 bin\basalt.exe。& goto :cleanfail)

if exist "%BASALT_DIR%" (
    echo [資訊] 移除舊版 %INSTALLED%...
    rmdir /s /q "%BASALT_DIR%"
    if exist "%BASALT_DIR%" (echo [錯誤] 無法刪除舊的 basalt 資料夾，請先關掉正在執行的 basalt。& goto :cleanfail)
)
move "%SRC%" "%BASALT_DIR%" >nul
if errorlevel 1 (
    rem 跨磁碟時 move 資料夾會失敗，改用 robocopy
    robocopy "%SRC%" "%BASALT_DIR%" /E /NFL /NDL /NJH /NJS /NP >nul
    if errorlevel 8 (echo [錯誤] 複製檔案失敗。& goto :cleanfail)
)
>"%BASALT_DIR%\VERSION.txt" echo %TAG%-windows-%ARCH%
rmdir /s /q "%WORK%" 2>nul
echo [完成] Basalt %TAG% 已安裝到 %BASALT_DIR%

:venv
rem ---------- 4. uv 與 Python 環境 ----------
call :find_uv
if not defined UV (
    echo [資訊] 安裝 uv ^(Python 套件管理工具^)...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://astral.sh/uv/install.ps1 | iex"
    call :find_uv
)
if not defined UV (echo [錯誤] 找不到 uv，請手動安裝: https://docs.astral.sh/uv/ & goto :fail)

rem 新版 release 附 pyproject.toml + uv.lock (uv sync)；
rem 舊版 (例如 v0.7.3) 只附 requirements.txt (venv + pip install)。
pushd "%BASALT_DIR%"
if exist "pyproject.toml" (
    echo [資訊] 建立 Basalt 的 Python 環境 ^(uv sync^)...
    "%UV%" sync
) else if exist "requirements.txt" (
    echo [資訊] 建立 Basalt 的 Python 環境 ^(.venv + requirements.txt^)...
    rem .venv 已存在就不重建，只更新套件：伺服器執行中時 python.exe 會被鎖住
    if not exist ".venv\Scripts\python.exe" "%UV%" venv --python ">=3.12" .venv
    "%UV%" pip install --python .venv\Scripts\python.exe -r requirements.txt
) else (
    echo [錯誤] 找不到 pyproject.toml 或 requirements.txt，無法建立 Python 環境。
    cmd /c exit 1
)
set "SYNC_ERR=%ERRORLEVEL%"
popd
if not "%SYNC_ERR%"=="0" (echo [錯誤] 建立 Python 環境失敗。& goto :fail)

rem ---------- 5. 加入使用者 PATH ----------
call :add_user_path "%BIN_DIR%"

rem ---------- 6. FFmpeg (影片輸入用；圖片輸入不需要) ----------
set "FF_OK=1"
call :install_ffmpeg
if errorlevel 1 (
    set "FF_OK=0"
    echo [警告] FFmpeg 沒有裝好：圖片輸入仍可用，影片輸入會關閉。可稍後重跑 1-install.cmd /force。
) else (
    call :add_user_path "%FF_DIR%\bin"
)

rem ---------- 7. CUDA 函式庫 (cuBLAS)：沒有就自動下載，並加入使用者 PATH ----------
echo.
echo [資訊] 檢查 cuBLAS ^(CUDA 13，%ARCH%^)...
set "CUDA_OK=1"
call :install_cuda
if errorlevel 1 set "CUDA_OK=0"

rem ---------- 8. 檢查環境 ----------
echo.
echo [資訊] 檢查驅動、GPU、cuBLAS...
echo ------------------------------------------------------------
set "PROBLEMS=0"
rem 新版有 basalt doctor；舊版 (例如 v0.7.3) 沒有，改用下面的手動檢查
set "DOCTOR_OUT=%TEMP%\basalt-doctor-%RANDOM%.txt"
"%BIN_DIR%\basalt.exe" doctor >"%DOCTOR_OUT%" 2>&1
findstr /c:"unknown argument" "%DOCTOR_OUT%" >nul
if errorlevel 1 (
    type "%DOCTOR_OUT%"
    del "%DOCTOR_OUT%" 2>nul
    goto :checks_done
)
del "%DOCTOR_OUT%" 2>nul

rem 用暫存檔接輸出: basalt.exe 在 for /f 裡會讀錯參數
set "BVER="
"%BIN_DIR%\basalt.exe" --version >"%DOCTOR_OUT%" 2>NUL && set /p BVER=<"%DOCTOR_OUT%"
del "%DOCTOR_OUT%" 2>nul
if defined BVER (echo   Basalt 引擎: %BVER%) else (echo   [問題] basalt.exe 無法執行。& set "PROBLEMS=1")

where nvidia-smi.exe >nul 2>&1
if errorlevel 1 (
    echo   [問題] 找不到 nvidia-smi，請安裝 NVIDIA 驅動。
    set "PROBLEMS=1"
) else (
    for /f "tokens=1,2,3 delims=," %%A in ('nvidia-smi --query-gpu^=name^,driver_version^,compute_cap --format^=csv^,noheader 2^>NUL ^| findstr /v /c:"N/A"') do echo   GPU:%%A  驅動:%%B  compute:%%C
)

if "%CUDA_OK%"=="1" (
    echo   cuBLAS: %CUDA_BIN%
) else (
    echo   [問題] 沒有可用的 cuBLAS 13，basalt 無法啟動。請看上面的訊息。
    set "PROBLEMS=1"
)

if exist "%BASALT_DIR%\.venv\Scripts\python.exe" (
    for /f "delims=" %%V in ('""%BASALT_DIR%\.venv\Scripts\python.exe" --version 2^>^&1"') do echo   Python 環境: %%V ^(%BASALT_DIR%\.venv^)
) else (
    echo   [問題] 找不到 %BASALT_DIR%\.venv
    set "PROBLEMS=1"
)

:checks_done
if "%FF_OK%"=="1" (
    echo   FFmpeg: %FF_DIR%\bin ^(影片輸入可用^)
) else (
    echo   [問題] FFmpeg 未安裝，影片輸入會關閉 ^(圖片輸入不受影響^)
)
echo ------------------------------------------------------------
echo.
if "%PROBLEMS%"=="1" (
    echo [注意] 上面有列出問題，請依提示修正後再啟動。
) else (
    echo [完成] 安裝結束。
)
echo        需求: Blackwell GPU ^(x64: compute 12.0；RTX Spark: 12.1^)、CUDA 13 的 cuBLAS
echo              ^(ARM64 需 CUDA 13.4+ 與 R616 以上驅動^)。
echo        新開的命令列視窗才會讀到新的 PATH。
echo        下一步: 執行 2-download.cmd 下載模型。
echo.
if not defined BASALT_NO_PAUSE pause
exit /b 0

:install_ffmpeg
if "%FORCE%"=="0" if exist "%FF_DIR%\bin\%FF_DLL%" (
    echo [資訊] FFmpeg %FF_SERIES% 已安裝，跳過下載。
    exit /b 0
)
if "%ARCH%"=="arm64" (set "FF_ARCH=winarm64") else (set "FF_ARCH=win64")
set "FF_ASSET=ffmpeg-n%FF_SERIES%-latest-%FF_ARCH%-lgpl-shared-%FF_SERIES%.zip"
set "FF_URL=https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/%FF_ASSET%"
set "FF_WORK=%TEMP%\basalt-ffmpeg-%RANDOM%%RANDOM%"
mkdir "%FF_WORK%\x" || exit /b 1
echo [資訊] 下載 FFmpeg %FF_SERIES% ^(%FF_ARCH%, shared^) ...
curl.exe -fL --retry 3 -o "%FF_WORK%\%FF_ASSET%" "%FF_URL%"
if errorlevel 1 (
    echo [錯誤] FFmpeg 下載失敗: %FF_URL%
    rmdir /s /q "%FF_WORK%" 2>nul
    exit /b 1
)
tar.exe -xf "%FF_WORK%\%FF_ASSET%" -C "%FF_WORK%\x"
if errorlevel 1 (
    echo [錯誤] FFmpeg 解壓縮失敗。
    rmdir /s /q "%FF_WORK%" 2>nul
    exit /b 1
)
set "FF_SRC="
for /d %%D in ("%FF_WORK%\x\*") do if exist "%%D\bin\%FF_DLL%" set "FF_SRC=%%D"
if not defined FF_SRC (
    echo [錯誤] FFmpeg 壓縮檔裡找不到 bin\%FF_DLL%。
    rmdir /s /q "%FF_WORK%" 2>nul
    exit /b 1
)
if exist "%FF_DIR%" rmdir /s /q "%FF_DIR%"
if exist "%FF_DIR%" (
    echo [錯誤] 無法刪除舊的 ffmpeg 資料夾，請先關掉正在執行的 basalt。
    rmdir /s /q "%FF_WORK%" 2>nul
    exit /b 1
)
move "%FF_SRC%" "%FF_DIR%" >nul
if errorlevel 1 robocopy "%FF_SRC%" "%FF_DIR%" /E /NFL /NDL /NJH /NJS /NP >nul
rmdir /s /q "%FF_WORK%" 2>nul
if not exist "%FF_DIR%\bin\%FF_DLL%" exit /b 1
echo [完成] FFmpeg 已安裝到 %FF_DIR%
exit /b 0

:install_cuda
rem 由 tools\install-cuda.ps1 判斷：PATH、CUDA Toolkit、cuda\bin 裡有沒有架構正確的 cuBLAS 13，
rem 都沒有就從 NVIDIA 下載 cuBLAS 和 CUDA runtime 到 cuda\bin (不用裝整個 Toolkit)
set "CUDA_BIN="
set "CUDA_FLAG="
set "CUDA_OUT=%TEMP%\basalt-cuda-%RANDOM%%RANDOM%.txt"
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\tools\install-cuda.ps1" -Arch %ARCH% -Dest "%ROOT%\cuda" -OutFile "%CUDA_OUT%" <NUL
if errorlevel 1 (
    del "%CUDA_OUT%" 2>nul
    exit /b 1
)
if not exist "%CUDA_OUT%" exit /b 1
for /f "usebackq tokens=1,2 delims=|" %%A in ("%CUDA_OUT%") do (
    set "CUDA_BIN=%%A"
    set "CUDA_FLAG=%%B"
)
del "%CUDA_OUT%" 2>nul
if not defined CUDA_BIN exit /b 1
rem 不在 PATH 上的 (下載到 cuda\bin、或只在 CUDA_PATH 找到的) 永久加入使用者 PATH
if /i not "%CUDA_FLAG%"=="path" call :add_user_path "%CUDA_BIN%"
exit /b 0

:add_user_path
rem 把 %1 加到使用者 PATH (永久) 與目前視窗的 PATH
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d='%~1'; $p=[Environment]::GetEnvironmentVariable('Path','User'); $parts=@(); if($p){$parts=$p -split ';' | Where-Object {$_}}; if($parts -contains $d){Write-Host '[資訊] PATH 已包含' $d} else {[Environment]::SetEnvironmentVariable('Path', (($parts + $d) -join ';'), 'User'); Write-Host '[完成] 已加入使用者 PATH:' $d}"
set "PATH=%~1;%PATH%"
exit /b 0

:find_uv
set "UV="
for /f "delims=" %%P in ('where uv.exe 2^>NUL') do if not defined UV set "UV=%%P"
if not defined UV if exist "%USERPROFILE%\.local\bin\uv.exe" set "UV=%USERPROFILE%\.local\bin\uv.exe"
if not defined UV if exist "%USERPROFILE%\.cargo\bin\uv.exe" set "UV=%USERPROFILE%\.cargo\bin\uv.exe"
exit /b 0

:cleanfail
if defined WORK rmdir /s /q "%WORK%" 2>nul
:fail
echo.
echo [失敗] 安裝未完成。
if not defined BASALT_NO_PAUSE pause
exit /b 1
