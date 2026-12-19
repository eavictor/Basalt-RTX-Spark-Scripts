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
setlocal EnableDelayedExpansion
rem ============================================================
rem  4-uninstall.cmd
rem  移除 1-install / 3-start 裝的東西：basalt\、ffmpeg\、cuda\、
rem  設定檔與 API key、桌面捷徑、Basalt 快取、加入使用者 PATH 的路徑、
rem  防火牆規則，以及系統安裝的 NVIDIA CUDA Toolkit。
rem  保留：models\ (模型請自己刪)、NVIDIA 顯示卡驅動程式、uv、這些腳本。
rem  用法: 4-uninstall.cmd [/y]   (/y = 不詢問直接移除)
rem ============================================================
set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "PS1=%ROOT%\tools\uninstall.ps1"
set "AUTO=0"
if /i "%~1"=="/y" set "AUTO=1"

echo ============================================================
echo  解除安裝 Basalt
echo ============================================================

if not exist "%PS1%" (
    echo [錯誤] 找不到 %PS1%
    goto :end_fail
)

rem ---------- 伺服器還在跑就不能刪 ----------
tasklist /fi "imagename eq basalt.exe" /nh 2>nul | find /i "basalt.exe" >nul
if not errorlevel 1 (
    echo [錯誤] basalt 正在執行，請先關掉 3-start 的視窗再解除安裝。
    goto :end_fail
)

rem ---------- 列出會移除什麼 ----------
set "PLAN_OUT=%TEMP%\basalt-uninstall-%RANDOM%%RANDOM%.txt"
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Mode Plan -Root "%ROOT%" -OutFile "%PLAN_OUT%" <NUL
set "NEED_ADMIN=user"
if exist "%PLAN_OUT%" (
    set /p NEED_ADMIN=<"%PLAN_OUT%"
    del "%PLAN_OUT%" 2>nul
)

if "%AUTO%"=="1" goto :do_user
echo.
set "ANS="
set /p "ANS=確定要移除上面這些嗎？[y/N]: "
if /i not "!ANS!"=="y" if /i not "!ANS!"=="yes" (
    echo 已取消，沒有移除任何東西。
    goto :end_ok
)

:do_user
echo.
echo [資訊] 移除本資料夾的程式、設定、捷徑、快取和 PATH...
set "USER_RC=0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Mode User -Root "%ROOT%" <NUL
if errorlevel 1 set "USER_RC=1"

if /i not "%NEED_ADMIN%"=="admin" goto :summary
echo.
echo [資訊] 移除防火牆規則和 CUDA Toolkit 需要系統管理員權限，請在跳出的視窗按「是」。
echo        CUDA Toolkit 解除安裝可能要幾分鐘。
set "U_PS1=%PS1%"
set "U_ROOT=%ROOT%"
set "U_LOG=%TEMP%\basalt-uninstall-admin-%RANDOM%%RANDOM%.txt"
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { $a = '-NoProfile -ExecutionPolicy Bypass -File \"' + $env:U_PS1 + '\" -Mode System -Root \"' + $env:U_ROOT + '\" -Log \"' + $env:U_LOG + '\"'; Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $a; exit 0 } catch { exit 1 }" <NUL
if errorlevel 1 (
    echo [警告] 沒有取得系統管理員權限，防火牆規則和 CUDA Toolkit 沒有移除。
    echo        之後可以再執行一次 4-uninstall.cmd。
    set "USER_RC=1"
) else (
    if exist "%U_LOG%" (
        type "%U_LOG%"
        del "%U_LOG%" 2>nul
    )
)

:summary
echo.
echo ============================================================
if "%USER_RC%"=="0" (
    echo  [完成] 已解除安裝。
) else (
    echo  [注意] 部分項目沒有移除，請看上面的訊息。
)
echo  保留: %ROOT%\models\ ^(模型，要刪請自己刪^)
echo        NVIDIA 顯示卡驅動程式、uv、這些腳本
echo  PATH 的變更要重新開啟命令列視窗才會生效。
echo ============================================================
if "%USER_RC%"=="0" goto :end_ok

:end_fail
if not defined BASALT_NO_PAUSE pause
exit /b 1

:end_ok
if not defined BASALT_NO_PAUSE pause
exit /b 0
