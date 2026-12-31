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
title Basalt - 下載模型

rem ============================================================
rem  2-download.cmd
rem  從 Hugging Face 下載模型到本資料夾的 models\ (curl，可續傳；下載完驗證 SHA-256)。
rem  用法: 2-download.cmd            (互動選單)
rem        2-download.cmd 1          (直接選，可以多個: "1 3"、"1,3"；a = 全部)
rem    1 = Qwen3.8 Flash-Next Uncensored DQ8
rem    2 = Qwen3.8 Flash-Next Uncensored DQ6_K
rem    3 = DeepSeek V4.1 Flash 1214 abliterated Mix-128G
rem    4 = Hy4.1-flash Unbound v1.0 NKQ-NVFP4
rem    5 = Hy4.1-flash Uncensored NVFP4 + DFly2.1
rem ============================================================

set "REPO1=klee100/Qwen3.8-Flash-Next-Uncensored-Basalt"
set "FILE1=Qwen3.8-FN-Uncensored-NVFP4-DQ8.basalt"
set "NEED1=124"
set "REPO2=klee100/Qwen3.8-Flash-Next-Uncensored-Basalt"
set "FILE2=Qwen3.8-FN-Uncensored-NVFP4-DQ6_K.basalt"
set "NEED2=123"
set "REPO3=disillusioned/DeepSeek-V4.1-Flash-1214-abliterated-Basalt-128G"
set "FILE3=DeepSeek-V4.1-Flash-1214-abliterated-Mix-128G.basalt"
set "NEED3=213"
set "REPO4=nokeepai/Hy4.1-flash-Unbound-v1.0-Basalt"
set "FILE4=Hy4.1-flash-Unbound-v1.0-NKQ-NVFP4.basalt"
set "NEED4=147"
set "REPO5=Provider/Hy4.1-flash-Uncensored-Basalt"
set "FILE5=Hy4.1-flash-Uncensored-NVFP4.basalt"
set "NEED5=148"
rem NEEDx = 每個檔案約需要的空間 (GiB)

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "MODELS=%ROOT%\models"

if not exist "%ROOT%\tools\hf-download.ps1" (
    echo [錯誤] 找不到 %ROOT%\tools\hf-download.ps1
    goto :fail
)

set "CHOICE=%*"
if defined CHOICE goto :check_choice

echo.
echo  可下載的模型
echo  ------------------------------------------------------------
echo   1^) Qwen3.8 Flash-Next Uncensored  DQ8          123.3 GiB
echo      %FILE1%
echo      精度較高，速度較慢。輸入: 文字、圖片、影片。Context: 262,144
echo.
echo   2^) Qwen3.8 Flash-Next Uncensored  DQ6_K        122.6 GiB
echo      %FILE2%
echo      精度略低，速度較快。輸入: 文字、圖片、影片。Context: 262,144
echo.
echo   3^) DeepSeek V4.1 Flash 1214 abliterated  Mix-128G  211.9 GiB
echo      %FILE3%
echo      部分 experts 從 SSD 讀取，速度較慢。輸入: 文字。Context: 1,048,576
echo.
echo   4^) Hy4.1-flash Unbound v1.0  NKQ-NVFP4        146.3 GiB
echo      %FILE4%
echo      拒答率較低，GPU 記憶體約 86 GiB。輸入: 文字、圖片。Context: 1,048,576
echo.
echo   5^) Hy4.1-flash Uncensored  NVFP4 + DFly2.1    147.9 GiB
echo      %FILE5%
echo      含 DFly2.1 加速，速度較快，GPU 記憶體約 86 GiB。輸入: 文字、圖片。Context: 1,048,576
echo.
echo   a^) 全部 ^(約 752 GiB^)
echo  ------------------------------------------------------------
echo  可複選，以空白或逗號分隔，例如: 1 3
echo  注意: 以上模型皆已移除安全對齊，使用者自負責任。
echo.
set /p "CHOICE=請選擇 [預設 1]: "
if not defined CHOICE set "CHOICE=1"

:check_choice
set "GET1=0"
set "GET2=0"
set "GET3=0"
set "GET4=0"
set "GET5=0"
set "BAD="
for %%C in (%CHOICE:,= %) do (
    if "%%C"=="1" (set "GET1=1") else if "%%C"=="2" (set "GET2=1") else if "%%C"=="3" (set "GET3=1") else if "%%C"=="4" (set "GET4=1") else if "%%C"=="5" (set "GET5=1") else if /i "%%C"=="a" (set "GET1=1" & set "GET2=1" & set "GET3=1" & set "GET4=1" & set "GET5=1") else set "BAD=%%C"
)
if defined BAD (
    echo [錯誤] 無效的選擇: %BAD%
    goto :fail
)
if "%GET1%%GET2%%GET3%%GET4%%GET5%"=="00000" (
    echo [錯誤] 沒有選擇任何模型。
    goto :fail
)

if not exist "%MODELS%" mkdir "%MODELS%"

rem ---------- 檢查磁碟空間 (已下載完的檔案不算) ----------
set /a NEED=0
if "%GET1%"=="1" if not exist "%MODELS%\%FILE1%" set /a NEED+=NEED1
if "%GET2%"=="1" if not exist "%MODELS%\%FILE2%" set /a NEED+=NEED2
if "%GET3%"=="1" if not exist "%MODELS%\%FILE3%" set /a NEED+=NEED3
if "%GET4%"=="1" if not exist "%MODELS%\%FILE4%" set /a NEED+=NEED4
if "%GET5%"=="1" if not exist "%MODELS%\%FILE5%" set /a NEED+=NEED5
set "FREE="
for /f "delims=" %%F in ('powershell -NoProfile -Command "[math]::Floor((Get-Item -LiteralPath '%MODELS%').PSDrive.Free/1GB)" ^<NUL') do set "FREE=%%F"
if defined FREE (
    echo [資訊] %MODELS% 所在磁碟剩餘 %FREE% GiB，約需 %NEED% GiB
    if %FREE% LSS %NEED% (
        echo [警告] 空間可能不足 ^(續傳時已下載的部分不必重抓^)。
        set "GOON="
        set /p "GOON=仍要繼續嗎? [y/N]: "
        call :is_yes GOON || goto :fail
    )
)

rem ---------- 下載 ----------
if "%GET1%"=="1" call :download "%REPO1%" "%FILE1%" || goto :fail
if "%GET2%"=="1" call :download "%REPO2%" "%FILE2%" || goto :fail
if "%GET3%"=="1" call :download "%REPO3%" "%FILE3%" || goto :fail
if "%GET4%"=="1" call :download "%REPO4%" "%FILE4%" || goto :fail
if "%GET5%"=="1" call :download "%REPO5%" "%FILE5%" || goto :fail

echo.
echo [完成] 模型已下載到 %MODELS%
dir /b "%MODELS%\*.basalt"
echo.
echo 下一步: 執行 3-start.cmd 啟動模型。
echo.
if not defined BASALT_NO_PAUSE pause
exit /b 0

:download
rem %1 = repo, %2 = 檔名。用 curl 下載 (可續傳)，下載完驗證大小和 SHA-256
echo.
echo [資訊] 下載 %~2 ^(%~1^) ...
echo        ^(檔案很大，可隨時 Ctrl+C 中斷，重跑本腳本會從中斷的地方續傳^)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\tools\hf-download.ps1" -Repo "%~1" -File "%~2" -Dir "%MODELS%" <NUL
if errorlevel 1 (
    echo [錯誤] %~2 下載失敗，請重跑本腳本續傳。
    exit /b 1
)
if not exist "%MODELS%\%~2" (
    echo [錯誤] 下載結束但找不到 %MODELS%\%~2
    exit /b 1
)
echo [完成] %~2
exit /b 0

rem 環境變數 %1 的值是 y / yes 嗎
:is_yes
call set "_V=%%%~1%%"
if /i "%_V%"=="y" exit /b 0
if /i "%_V%"=="yes" exit /b 0
exit /b 1

:fail
echo.
echo [失敗] 下載未完成。
if not defined BASALT_NO_PAUSE pause
exit /b 1
