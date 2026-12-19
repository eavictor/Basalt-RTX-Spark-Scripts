# 4-uninstall.cmd 呼叫。三種模式：
#   -Mode Plan    列出會移除什麼 (不動任何東西)；需要系統管理員的項目寫到 -OutFile
#   -Mode User    移除使用者層級的東西 (本資料夾的程式、設定、PATH、捷徑、快取)
#   -Mode System  需要系統管理員：防火牆規則、系統安裝的 NVIDIA CUDA Toolkit
#
# 一律保留：models\ (模型)、NVIDIA 顯示卡驅動程式、uv、腳本本身。

param(
    [Parameter(Mandatory = $true)][ValidateSet('Plan', 'User', 'System')][string]$Mode,
    [Parameter(Mandatory = $true)][string]$Root,
    [string]$OutFile,
    [string]$Log
)

$ErrorActionPreference = 'Continue'
$Root = $Root.TrimEnd('\')
$TOOLKIT_ROOT = 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA'
$SHORTCUTS = @('Basalt LLM.lnk', 'Basalt Qwen3.8-FN Uncensored.lnk')   # 新名稱、舊版的名稱

# ---------- 要移除的項目 ----------
$folders   = @('basalt', 'ffmpeg', 'cuda') | ForEach-Object { Join-Path $Root $_ } | Where-Object { Test-Path -LiteralPath $_ }
$files     = @(Get-ChildItem -LiteralPath $Root -File -Force -ErrorAction SilentlyContinue |
               Where-Object { $_.Name -in @('basalt_config.json', 'api_key.txt') -or $_.Name -like 'basalt_config.totals*.json' } |
               ForEach-Object { $_.FullName })
$cacheDir  = Join-Path $env:USERPROFILE '.cache\basalt'
$desktop   = [Environment]::GetFolderPath('Desktop')
$shortcuts = @($SHORTCUTS | ForEach-Object { Join-Path $desktop $_ } | Where-Object { Test-Path -LiteralPath $_ })

# 使用者 PATH 裡 1-install 加的：本資料夾底下的、以及 CUDA Toolkit 的
function Get-UserPathRemovals {
    $p = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $p) { return @() }
    @($p -split ';' | Where-Object { $_ } | Where-Object {
        $d = $_.Trim('"').TrimEnd('\')
        $d -like "$Root\*" -or $d -like "$TOOLKIT_ROOT\*"
    })
}

# 系統安裝的 CUDA Toolkit：只認 "NVIDIA CUDA ..." 和 Toolkit 附帶的 Nsight 工具。
# 顯示卡驅動、HD 音訊、NVIDIA App、PhysX、Container 等一律排除。
function Get-ToolkitPackages {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object {
        $n = "$($_.DisplayName)"
        $_.UninstallString -and
        ($n -like 'NVIDIA CUDA*' -or $n -like 'NVIDIA Nsight Compute*' -or $n -like 'NVIDIA Nsight Systems*' -or
         $n -like 'NVIDIA Nsight Visual Studio Edition*' -or $n -like 'NVIDIA Tools Extension SDK*') -and
        $n -notmatch 'Graphics Driver|圖形驅動程式|图形驱动程序|Display Driver|HD Audio|HD 音訊|NVIDIA App|PhysX|Container|Control Panel' -and
        "$($_.UninstallString)" -notmatch '(?i)Display\.Driver|HDAudio|PhysX|NvApp|FrameView|GFExperience'
    } | Sort-Object DisplayName -Unique)
}
function Get-ToolkitFolders {
    @(Get-ChildItem -LiteralPath $TOOLKIT_ROOT -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
}
function Get-FirewallRules {
    @(Get-NetFirewallRule -DisplayName 'Basalt-LLM-TCP-*' -ErrorAction SilentlyContinue)
}

# ======================================================================
if ($Mode -eq 'Plan') {
    $pathRm   = Get-UserPathRemovals
    $pkgs     = Get-ToolkitPackages
    $tkDirs   = Get-ToolkitFolders
    $fwRules  = Get-FirewallRules

    Write-Host ''
    Write-Host ' 會移除：'
    foreach ($f in $folders) { Write-Host ('   資料夾  {0}' -f $f) }
    foreach ($f in $files)   { Write-Host ('   檔案    {0}' -f $f) }
    if (Test-Path -LiteralPath $cacheDir) { Write-Host ('   快取    {0}' -f $cacheDir) }
    foreach ($s in $shortcuts) { Write-Host ('   捷徑    {0}' -f $s) }
    foreach ($d in $pathRm)  { Write-Host ('   PATH    {0}' -f $d) }
    $admin = $false
    foreach ($r in $fwRules) { Write-Host ('   防火牆  {0} (需要系統管理員)' -f $r.DisplayName); $admin = $true }
    foreach ($p in $pkgs)    { Write-Host ('   CUDA    {0} {1} (解除安裝，需要系統管理員)' -f $p.DisplayName, $p.DisplayVersion); $admin = $true }
    foreach ($d in $tkDirs)  { Write-Host ('   CUDA    {0} (殘留的資料夾，需要系統管理員)' -f $d); $admin = $true }
    if (-not ($folders -or $files -or $pathRm -or $fwRules -or $pkgs -or $tkDirs -or
              (Test-Path -LiteralPath $cacheDir) -or $shortcuts)) {
        Write-Host '   (沒有東西要移除)'
    }
    Write-Host ''
    Write-Host ' 會保留：'
    Write-Host ('   模型    {0}\models\ (要刪請自己刪)' -f $Root)
    Write-Host '   NVIDIA 顯示卡驅動程式、uv、這些腳本'
    if ($OutFile) { [IO.File]::WriteAllText($OutFile, $(if ($admin) { 'admin' } else { 'user' })) }
    exit 0
}

# ======================================================================
if ($Mode -eq 'User') {
    $fail = 0
    foreach ($f in $folders + $files) {
        Remove-Item -LiteralPath $f -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $f) { Write-Host ('  [失敗] 無法刪除 {0} (檔案可能還在使用中)' -f $f); $fail++ }
        else { Write-Host ('  已刪除 {0}' -f $f) }
    }
    if (Test-Path -LiteralPath $cacheDir) {
        Remove-Item -LiteralPath $cacheDir -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $cacheDir) { Write-Host ('  [失敗] 無法刪除 {0}' -f $cacheDir); $fail++ }
        else { Write-Host ('  已刪除 {0}' -f $cacheDir) }
    }
    foreach ($s in $shortcuts) {
        Remove-Item -LiteralPath $s -Force -ErrorAction SilentlyContinue
        Write-Host ('  已刪除捷徑 {0}' -f $s)
    }
    $rm = Get-UserPathRemovals
    if ($rm) {
        $keep = @(([Environment]::GetEnvironmentVariable('Path', 'User') -split ';') | Where-Object { $_ -and ($rm -notcontains $_) })
        [Environment]::SetEnvironmentVariable('Path', ($keep -join ';'), 'User')
        foreach ($d in $rm) { Write-Host ('  已從使用者 PATH 移除 {0}' -f $d) }
    }
    exit $(if ($fail) { 1 } else { 0 })
}

# ======================================================================
if ($Mode -eq 'System') {
    # 在系統管理員視窗裡執行，結果寫到 -Log 給 4-uninstall.cmd 顯示
    $out = New-Object System.Collections.Generic.List[string]
    function Say([string]$s) { $out.Add($s); Write-Host $s }
    try {
        foreach ($r in Get-FirewallRules) {
            Remove-NetFirewallRule -Name $r.Name -ErrorAction SilentlyContinue
            Say ('  已刪除防火牆規則 {0}' -f $r.DisplayName)
        }
        foreach ($p in Get-ToolkitPackages) {
            Say ('  解除安裝 {0} {1} ...' -f $p.DisplayName, $p.DisplayVersion)
            $cmd = if ($p.QuietUninstallString) { $p.QuietUninstallString } else { $p.UninstallString }
            if ($cmd -match '(?i)msiexec') { $cmd = ($cmd -replace '(?i)/I\{', '/X{') + ' /qn /norestart' }
            elseif ($cmd -match '(?i)NVI2\.DLL' -and $cmd -notmatch '(?i)-silent') { $cmd += ' -silent' }   # NVIDIA 安裝程式的無人值守模式
            $proc = Start-Process -FilePath $env:ComSpec -ArgumentList ('/s /c "' + $cmd + '"') -Wait -PassThru -WindowStyle Hidden
            Say ('    結束代碼 {0}' -f $proc.ExitCode)
        }
        # 解除安裝後還留著的 Toolkit 資料夾、環境變數和系統 PATH
        foreach ($d in Get-ToolkitFolders) {
            Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $d) { Say ('  [失敗] 無法刪除 {0}' -f $d) } else { Say ('  已刪除 {0}' -f $d) }
        }
        if ((Test-Path -LiteralPath $TOOLKIT_ROOT) -and -not (Get-ChildItem -LiteralPath $TOOLKIT_ROOT -Force)) {
            Remove-Item -LiteralPath $TOOLKIT_ROOT -Force -ErrorAction SilentlyContinue
            $parent = Split-Path $TOOLKIT_ROOT
            if ((Test-Path -LiteralPath $parent) -and -not (Get-ChildItem -LiteralPath $parent -Force)) {
                Remove-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
            }
        }
        $envKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
        foreach ($v in (Get-Item $envKey).Property | Where-Object { $_ -like 'CUDA_PATH*' }) {
            $val = (Get-ItemProperty $envKey).$v
            if (-not (Test-Path -LiteralPath $val)) {
                [Environment]::SetEnvironmentVariable($v, $null, 'Machine')
                Say ('  已移除系統環境變數 {0}' -f $v)
            }
        }
        $mp = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $parts = @($mp -split ';' | Where-Object { $_ })
        $gone = @($parts | Where-Object { $_.Trim('"') -like "$TOOLKIT_ROOT\*" -and -not (Test-Path -LiteralPath $_.Trim('"')) })
        if ($gone) {
            [Environment]::SetEnvironmentVariable('Path', (@($parts | Where-Object { $gone -notcontains $_ }) -join ';'), 'Machine')
            foreach ($d in $gone) { Say ('  已從系統 PATH 移除 {0}' -f $d) }
        }
    } catch {
        Say ('  [錯誤] {0}' -f $_.Exception.Message)
    } finally {
        if ($Log) { [IO.File]::WriteAllLines($Log, $out, (New-Object Text.UTF8Encoding $true)) }
    }
    exit 0
}
