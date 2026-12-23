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
setlocal EnableExtensions EnableDelayedExpansion
title Basalt

rem ============================================================
rem  3-start.cmd
rem  啟動 Basalt 伺服器。第一次執行時: 選擇模型、偵測本機環境並建議
rem  context 和 parallel、寫入 basalt_config.json、在桌面建立捷徑。
rem  用法: 3-start.cmd           (啟動)
rem        3-start.cmd /select   (重新選擇模型，並重建捷徑)
rem ============================================================

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "MODELS=%ROOT%\models"
set "CONFIG=%ROOT%\basalt_config.json"
set "KEYFILE=%ROOT%\api_key.txt"
set "SHORTCUT_NAME=Basalt LLM"

rem ----- 預設啟動參數 (選模型後依模型調整 ALIAS、KV、VISION、context 上限) -----
set "ALIAS=qwen3.8-fn-uncensored"
set "MAX_CONTEXT=262144"
set "CTX_MAX=262144"
rem 2 個就好，留記憶體給同一台上的其他模型 (例如 Qwen-ASR)
set "MAX_RUNNING=2"
set "KV=int8"
set "PORT=8080"
rem 0.0.0.0 = 區網也能連 (一定要有 API key，下面會自動產生)；127.0.0.1 = 只有本機
set "HOST=0.0.0.0"
rem 圖片/影片輸入: dynamic = 編碼器在主 GPU 上，平時不佔 VRAM；off = 關閉
set "VISION=dynamic"

rem FFmpeg (影片輸入用) 放在 PATH 最前面: 從桌面捷徑啟動時可能還讀不到新的 PATH
if exist "%ROOT%\ffmpeg\bin" set "PATH=%ROOT%\ffmpeg\bin;%PATH%"
rem 1-install 自動下載的 cuBLAS (沒有 CUDA Toolkit 時)，同樣放前面
if exist "%ROOT%\cuda\bin\cublas64_13.dll" set "PATH=%ROOT%\cuda\bin;%PATH%"

rem ---------- 找 basalt.exe ----------
set "BASALT="
if exist "%ROOT%\basalt\bin\basalt.exe" set "BASALT=%ROOT%\basalt\bin\basalt.exe"
if not defined BASALT for /f "delims=" %%P in ('where basalt.exe 2^>NUL') do if not defined BASALT set "BASALT=%%P"
if not defined BASALT (
    echo [錯誤] 找不到 basalt.exe，請先執行 1-install.cmd。
    goto :fail
)

set "FIRST_RUN=0"
if not exist "%CONFIG%" set "FIRST_RUN=1"
if /i "%~1"=="/select" set "FIRST_RUN=1"
if /i "%~1"=="--select" set "FIRST_RUN=1"
if "%FIRST_RUN%"=="0" goto :run

rem ============================================================
rem  第一次啟動: 選模型
rem ============================================================
set /a N=0
if exist "%MODELS%\*.basalt" (
    for /f "delims=" %%F in ('dir /b /o-n "%MODELS%\*.basalt"') do (
        set /a N+=1
        set "M!N!=%%F"
    )
)
if %N%==0 (
    echo [錯誤] %MODELS% 裡沒有 .basalt 模型，請先執行 2-download.cmd。
    goto :fail
)

if %N%==1 (
    set "PICK=1"
    echo [資訊] 只找到一個模型: !M1!
) else (
    echo.
    echo  選擇要啟動的模型:
    echo  ------------------------------------------------------------
    for /l %%I in (1,1,%N%) do echo   %%I^) !M%%I!
    echo  ------------------------------------------------------------
    set "PICK="
    set /p "PICK=請輸入編號 [預設 1]: "
    if not defined PICK set "PICK=1"
)
set "PICK=!PICK: =!"
set "MODEL_FILE="
for /l %%I in (1,1,%N%) do if "!PICK!"=="%%I" set "MODEL_FILE=!M%%I!"
if not defined MODEL_FILE (
    echo [錯誤] 無效的編號: !PICK!
    goto :fail
)

rem ---------- 依模型調整設定 ----------
set "MODEL_NAME=Qwen3.8 Flash-Next Uncensored"
echo !MODEL_FILE! | findstr /b /i "DeepSeek" >nul
if not errorlevel 1 (
    rem DeepSeek V4.1 Flash: 只有文字、KV 用 fp8、context 最長 1,048,576、需要 Basalt 0.8.0 以上
    set "MODEL_NAME=DeepSeek V4.1 Flash abliterated"
    set "ALIAS=deepseek-v4.1-flash-abliterated"
    set "KV=fp8"
    set "VISION=off"
    set "CTX_MAX=1048576"
    set "MAX_CONTEXT=131072"
    set "MAX_RUNNING=1"
    call :need_basalt 8 || goto :fail
)
echo [資訊] 模型: !MODEL_NAME! ^(!MODEL_FILE!^)

rem ---------- 偵測本機環境，說明上限並給建議值 ----------
set "REC_CTX=%MAX_CONTEXT%"
set "REC_PAR=%MAX_RUNNING%"
set "REC_MAX=64"
set "REC_FILE=%TEMP%\basalt-rec-%RANDOM%%RANDOM%.txt"
if exist "%ROOT%\tools\recommend.ps1" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\tools\recommend.ps1" -Model "%MODELS%\!MODEL_FILE!" -OutFile "%REC_FILE%" <NUL
) else (
    echo [警告] 找不到 tools\recommend.ps1，用預設值 context %MAX_CONTEXT%、parallel %MAX_RUNNING%。
)
if exist "%REC_FILE%" (
    for /f "usebackq tokens=1,2,3 delims=," %%A in ("%REC_FILE%") do (
        set "REC_CTX=%%A"
        set "REC_PAR=%%B"
        set "REC_MAX=%%C"
    )
    del "%REC_FILE%" 2>nul
)

:ask_ctx
set "IN_CTX="
set /p "IN_CTX=Context 長度 [Enter = 建議 !REC_CTX!；4096 ~ !CTX_MAX!，可寫 128k]: "
if not defined IN_CTX set "IN_CTX=!REC_CTX!"
set "IN_MUL=1"
if /i "!IN_CTX:~-1!"=="k" (
    set "IN_CTX=!IN_CTX:~0,-1!"
    set "IN_MUL=1024"
)
echo(%IN_CTX%| findstr /r "^[0-9][0-9]*$" >nul || (echo [錯誤] 請輸入數字。& goto :ask_ctx)
set /a "IN_CTX=IN_CTX*IN_MUL"
if !IN_CTX! LSS 4096 (echo [錯誤] 最小 4096。& goto :ask_ctx)
if !IN_CTX! GTR !CTX_MAX! (echo [錯誤] 這個模型最多 !CTX_MAX!。& goto :ask_ctx)

:ask_par
set "IN_PAR="
set /p "IN_PAR=Parallel 併發數 [Enter = 建議 !REC_PAR!；1 ~ 64，這台最多約 !REC_MAX!]: "
if not defined IN_PAR set "IN_PAR=!REC_PAR!"
echo(%IN_PAR%| findstr /r "^[0-9][0-9]*$" >nul || (echo [錯誤] 請輸入數字。& goto :ask_par)
if !IN_PAR! LSS 1 (echo [錯誤] 最小 1。& goto :ask_par)
if !IN_PAR! GTR 64 (echo [錯誤] Basalt 最多 64。& goto :ask_par)
if !IN_PAR! GTR !REC_MAX! echo [警告] 超過這台估計的上限 !REC_MAX!，記憶體可能不夠，所有 slot 同時用到長 context 時請求會被拒絕或等待。

set "MAX_CONTEXT=!IN_CTX!"
set "MAX_RUNNING=!IN_PAR!"

rem ---------- 寫入 basalt_config.json (路徑相對於設定檔) ----------
> "%CONFIG%" (
    echo {
    echo   "version": 2,
    echo   "models": [
    echo     {
    echo       "model": "models/!MODEL_FILE!",
    echo       "alias": "%ALIAS%",
    echo       "max-context": %MAX_CONTEXT%,
    echo       "max-running": %MAX_RUNNING%,
    echo       "kv": "%KV%",
    echo       "vision": "%VISION%"
    echo     }
    echo   ],
    echo   "server": { "host": "%HOST%", "port": %PORT%, "open": false }
    echo }
)
echo [完成] 已寫入 %CONFIG%
echo        模型 !MODEL_FILE!，context %MAX_CONTEXT%，parallel %MAX_RUNNING%，KV %KV%，vision %VISION%

rem ---------- 桌面捷徑 ----------
powershell -NoProfile -ExecutionPolicy Bypass -Command "$desk=[Environment]::GetFolderPath('Desktop'); $lnk=Join-Path $desk '%SHORTCUT_NAME%.lnk'; $s=(New-Object -ComObject WScript.Shell).CreateShortcut($lnk); $s.TargetPath='%~f0'; $s.WorkingDirectory='%ROOT%'; $s.IconLocation='%BASALT%,0'; $s.Description='Start Basalt'; $s.Save(); Write-Host '[完成] 已建立桌面捷徑:' $lnk" <NUL

:run
rem ============================================================
rem  啟動伺服器
rem ============================================================
rem ---------- API key: 沒有就產生一個，存在 api_key.txt ----------
if not exist "%KEYFILE%" (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "$b=New-Object byte[] 24; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); $k='sk-basalt-'+(($b | ForEach-Object { $_.ToString('x2') }) -join ''); [IO.File]::WriteAllText('%KEYFILE%', $k)" <NUL
    if exist "%KEYFILE%" echo [完成] 已產生新的 API key，存在 %KEYFILE%
)
set "API_KEY="
if exist "%KEYFILE%" set /p API_KEY=<"%KEYFILE%"
if not defined API_KEY (
    echo [錯誤] 無法讀取 API key: %KEYFILE%
    echo        刪除這個檔案後重新執行，會自動產生新的 key。
    goto :fail
)

rem 從設定檔讀實際的 host、port 和模型名稱 (使用者可能改過)
for /f "tokens=1,2,3,4 delims=|" %%A in ('powershell -NoProfile -Command "try { $c = Get-Content -Raw -LiteralPath '%CONFIG%' | ConvertFrom-Json; $p = $c.server.port; $a = $c.models[0].alias; $h = $c.server.host; $v = $c.models[0].vision; if (-not $p) { $p = 8080 }; if (-not $a) { $a = '-' }; if (-not $h) { $h = '127.0.0.1' }; if (-not $v) { $v = 'off' }; '{0}|{1}|{2}|{3}' -f $p, $a, $h, $v } catch {}" ^<NUL') do (
    set "PORT=%%A"
    set "ALIAS=%%B"
    set "HOST=%%C"
    set "VISION=%%D"
)
set "LAN=1"
if "%HOST%"=="127.0.0.1" set "LAN=0"
if /i "%HOST%"=="localhost" set "LAN=0"
if "%HOST%"=="::1" set "LAN=0"
if "%LAN%"=="1" call :firewall
echo.
echo [資訊] 設定檔: %CONFIG%
type "%CONFIG%"
echo.
echo ============================================================
echo  API key: !API_KEY!
echo ============================================================
echo  網頁介面: http://127.0.0.1:%PORT%/
echo            ^(不會自動開啟，要用時自己打開；第一次開啟時貼上上面的 key^)
echo  OpenAI 相容 API: http://127.0.0.1:%PORT%/v1
echo            標頭 Authorization: Bearer ^<key^>  或  x-api-key: ^<key^>
if "%LAN%"=="1" (
    echo  區網其他電腦用: 把 127.0.0.1 換成這台的 IP
    powershell -NoProfile -Command "Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and $_.InterfaceAlias -notlike 'vEthernet*' -and $_.InterfaceAlias -notlike '*Loopback*' } | ForEach-Object { '            http://{0}:%PORT%/   [{1}]' -f $_.IPAddress, $_.InterfaceAlias }" <NUL
) else (
    echo  只有本機能連 ^(設定檔 host 是 %HOST%^)
)
echo  模型名稱: %ALIAS%
if /i "%VISION%"=="off" (
    echo  圖片/影片: 關閉 ^(這個模型只有文字，或設定檔 vision 是 off^)
) else (
    echo  圖片/影片: 啟動後 console 的 video 那行會顯示影片輸入是否可用 ^(需要 FFmpeg^)
)
echo  換 key: 刪除 api_key.txt 後重新啟動
echo ============================================================
echo  console 出現 loaded 代表載入完成。關閉此視窗或按 Ctrl+C 停止伺服器。
echo.
"%BASALT%" serve --config "%CONFIG%" --api-key-file "%KEYFILE%"
set "RC=%ERRORLEVEL%"
echo.
echo [資訊] basalt 已結束 ^(代碼 %RC%^)。
if not defined BASALT_NO_PAUSE pause
exit /b %RC%

:need_basalt
rem 需要 Basalt 0.%1 以上 (看 basalt\VERSION.txt，例如 v0.8.0-windows-arm64)
set "BV="
if exist "%ROOT%\basalt\VERSION.txt" set /p BV=<"%ROOT%\basalt\VERSION.txt"
set "BV_MINOR="
for /f "tokens=2 delims=." %%V in ("!BV!") do set "BV_MINOR=%%V"
if not defined BV_MINOR exit /b 0
if !BV_MINOR! GEQ %1 exit /b 0
echo [錯誤] 這個模型需要 Basalt 0.%1.0 以上，目前是 !BV!。
echo        請先關掉正在執行的 basalt，再執行 1-install.cmd 更新。
exit /b 1

:firewall
rem 區網要連進來，Windows 防火牆要允許這個 port (只開私人/網域網路，公用網路不開)
set "FW_RULE=Basalt-LLM-TCP-%PORT%"
netsh advfirewall firewall show rule name="%FW_RULE%" >nul 2>&1
if not errorlevel 1 goto :firewall_profile
echo.
echo [資訊] Windows 防火牆還沒有允許 TCP %PORT% 連入，區網的電腦會連不到。
echo        要新增防火牆規則 %FW_RULE% 嗎？只套用在私人和網域網路，會跳出系統管理員確認視窗。
set "FW_ANS="
set /p "FW_ANS=新增規則? [Y/n]: "
if /i "%FW_ANS%"=="n" (
    echo [警告] 沒有新增防火牆規則，區網可能連不到。下次啟動會再問。
    exit /b 0
)
powershell -NoProfile -Command "try { $p = Start-Process netsh -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList 'advfirewall firewall add rule name=%FW_RULE% dir=in action=allow protocol=TCP localport=%PORT% profile=private,domain'; exit $p.ExitCode } catch { exit 1 }" <NUL
netsh advfirewall firewall show rule name="%FW_RULE%" >nul 2>&1
if errorlevel 1 (
    echo [警告] 防火牆規則沒有建立 ^(可能取消了管理員確認^)，區網可能連不到。
    exit /b 0
)
echo [完成] 已新增防火牆規則 %FW_RULE%
:firewall_profile
rem 規則只開私人/網域網路；目前連線若是公用網路，區網一樣連不到
powershell -NoProfile -Command "Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.NetworkCategory -eq 'Public' } | ForEach-Object { Write-Host ('[警告] 網路 ' + $_.InterfaceAlias + ' 是公用網路，防火牆規則不會套用。家裡或公司的網路請到 設定 > 網路和網際網路 改成私人網路。') }" <NUL
exit /b 0

:fail
echo.
if not defined BASALT_NO_PAUSE pause
exit /b 1
