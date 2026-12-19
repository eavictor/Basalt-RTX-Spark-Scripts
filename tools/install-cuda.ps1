# 1-install.cmd 呼叫：確保有 Basalt 需要的 CUDA 13 函式庫 (cuBLAS 和 CUDA runtime)。
#
# Basalt 執行時會載入 cublas64_13.dll 和 cublasLt64_13.dll，DLL 的架構必須跟 basalt.exe 一樣
# (RTX Spark 是 ARM64，x64 的 DLL 載入不了)。依序找：
#   1. PATH 裡的 cublas64_13.dll
#   2. CUDA Toolkit (%CUDA_PATH% 等) 的 bin\arm64、bin\x64、bin
#   3. 本資料夾的 cuda\bin (之前下載過的)
# 都沒有 (或架構不對) 就從 NVIDIA 下載 CUDA 13 的 cuBLAS 和 CUDA runtime 套件
# (不用裝整個 CUDA Toolkit)，驗證 SHA-256 後解壓到 cuda\bin。
#
# 找到或裝好的資料夾寫到 -OutFile，1-install.cmd 會把它加入使用者 PATH。
# 結束代碼：0 = 可用，1 = 失敗。

param(
    [Parameter(Mandatory = $true)][ValidateSet('x64', 'arm64')][string]$Arch,
    [Parameter(Mandatory = $true)][string]$Dest,      # 下載時的安裝位置，例如 <root>\cuda
    [Parameter(Mandatory = $true)][string]$OutFile,
    [switch]$Force                                    # 不管現有的，一律重新下載
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$REDIST   = 'https://developer.download.nvidia.com/compute/cuda/redist/'
$PACKAGES = @('libcublas', 'cuda_cudart')            # cuBLAS + CUDA runtime
$NEED     = @('cublas64_13.dll', 'cublasLt64_13.dll')
$platform = if ($Arch -eq 'arm64') { 'windows-arm64' } else { 'windows-x86_64' }
$wantPE   = if ($Arch -eq 'arm64') { 0xAA64 } else { 0x8664 }

function Get-PEMachine([string]$path) {
    try {
        $fs = [IO.File]::OpenRead($path)
        try {
            $buf = New-Object byte[] 4096
            [void]$fs.Read($buf, 0, $buf.Length)
            $pe = [BitConverter]::ToInt32($buf, 0x3C)
            return [BitConverter]::ToUInt16($buf, $pe + 4)
        } finally { $fs.Close() }
    } catch { return 0 }
}

# 這個資料夾有沒有完整、架構正確的 cuBLAS
function Test-CudaDir([string]$dir) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return $false }
    foreach ($n in $NEED) {
        $p = Join-Path $dir $n
        if (-not (Test-Path -LiteralPath $p)) { return $false }
        if ((Get-PEMachine $p) -ne $wantPE) { return $false }
    }
    return $true
}

# -OutFile: 「資料夾|path」= 已在 PATH；「資料夾|add」= 要加入 PATH
function Done([string]$dir, [string]$how, [switch]$OnPath) {
    Write-Host ('  cuBLAS: {0} ({1})' -f (Join-Path $dir 'cublas64_13.dll'), $how)
    $flag = if ($OnPath) { 'path' } else { 'add' }
    [IO.File]::WriteAllText($OutFile, ($dir + '|' + $flag))
    exit 0
}

$localBin = Join-Path $Dest 'bin'

if (-not $Force) {
    # 1. PATH
    $wrongArch = $null
    foreach ($d in ($env:Path -split ';' | Where-Object { $_ })) {
        $d = $d.Trim('"')
        if (Test-Path -LiteralPath (Join-Path $d 'cublas64_13.dll')) {
            if (Test-CudaDir $d) { Done $d '已在 PATH' -OnPath }
            elseif (-not $wrongArch) { $wrongArch = $d }
        }
    }
    if ($wrongArch) {
        Write-Host ('  [注意] PATH 裡的 {0} 不是 {1} 版，不能用，改找別的。' -f $wrongArch, $Arch)
    }

    # 2. CUDA Toolkit
    $roots = @(Get-ChildItem env: | Where-Object { $_.Name -like 'CUDA_PATH*' } | ForEach-Object { $_.Value })
    $roots += @(Get-ChildItem 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13*' -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | ForEach-Object { $_.FullName })
    foreach ($r in ($roots | Select-Object -Unique)) {
        foreach ($sub in @("bin\$Arch", 'bin\x64', 'bin\arm64', 'bin')) {
            $d = Join-Path $r $sub
            if (Test-CudaDir $d) { Done $d 'CUDA Toolkit' }
        }
    }

    # 3. 之前下載過的
    if (Test-CudaDir $localBin) { Done $localBin '之前已下載' }
}

# ---------- 下載 ----------
Write-Host ('  找不到 {0} 版的 cuBLAS 13，從 NVIDIA 下載 (不需要安裝整個 CUDA Toolkit)...' -f $Arch)
try {
    # 找最新的 CUDA 13.x 套件清單
    $index = (Invoke-WebRequest -UseBasicParsing $REDIST).Content
    $vers = [regex]::Matches($index, 'redistrib_(13\.\d+\.\d+)\.json') | ForEach-Object { $_.Groups[1].Value } |
            Sort-Object { [version]$_ } -Unique
    if (-not $vers) { throw '找不到 CUDA 13 的套件清單' }
    $ver = @($vers)[-1]
    $manifest = Invoke-RestMethod ($REDIST + "redistrib_$ver.json")
    Write-Host ('  CUDA {0}，平台 {1}' -f $ver, $platform)

    $work = Join-Path $env:TEMP ('basalt-cuda-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $work | Out-Null
    $stage = Join-Path $work 'bin'
    New-Item -ItemType Directory -Path $stage | Out-Null
    try {
        foreach ($pkg in $PACKAGES) {
            $entry = $manifest.$pkg.$platform
            if (-not $entry) { throw "$pkg 沒有 $platform 版" }
            $url = $REDIST + $entry.relative_path
            $zip = Join-Path $work (Split-Path -Leaf $entry.relative_path)
            Write-Host ('  下載 {0} {1} ({2:N0} MB)...' -f $pkg, $manifest.$pkg.version, ($entry.size / 1MB))
            & curl.exe -fL --retry 3 -o $zip $url
            if ($LASTEXITCODE -ne 0) { throw "下載失敗: $url" }
            $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash
            if ($hash -ne $entry.sha256.ToUpper()) { throw "$pkg 的 SHA-256 不符，檔案可能損壞" }
            $x = Join-Path $work ($pkg + '-x')
            New-Item -ItemType Directory -Path $x | Out-Null
            & tar.exe -xf $zip -C $x
            if ($LASTEXITCODE -ne 0) { throw "$pkg 解壓縮失敗" }
            # 只要 bin 底下的 DLL
            Get-ChildItem -LiteralPath $x -Recurse -Filter '*.dll' |
                Where-Object { $_.FullName -match '\\bin\\' } |
                Copy-Item -Destination $stage -Force
            Remove-Item -LiteralPath $zip -Force
        }
        if (-not (Test-CudaDir $stage)) { throw "下載的套件裡沒有 $Arch 版的 cublas64_13.dll" }

        if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Recurse -Force }
        New-Item -ItemType Directory -Path $Dest | Out-Null
        Move-Item -LiteralPath $stage -Destination $localBin
        [IO.File]::WriteAllText((Join-Path $Dest 'VERSION.txt'), "CUDA $ver $platform")
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    Done $localBin "已下載 CUDA $ver"
} catch {
    Write-Host ('  [問題] 無法自動安裝 cuBLAS：{0}' -f $_.Exception.Message)
    Write-Host '         可手動安裝 CUDA 13 Toolkit (ARM64 需 13.4 以上)：https://developer.nvidia.com/cuda-downloads'
    exit 1
}
