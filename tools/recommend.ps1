# 3-start.cmd 第一次執行時呼叫：偵測本機環境，說明 Basalt 和 Qwen3.8-Flash-Next 的
# 併發與 context 上限，並給出建議值。建議值寫到 -OutFile：「context,parallel,最大併發」。
#
# 記憶體數字是這個模型 (Qwen3.8-FN-Uncensored-NVFP4-DQ8, Basalt v0.7.3) 在 RTX Spark 上
# 實際載入時 engine.log 記下的值：
#   - 載入到 GPU 的權重 (experts + dense + MTP drafter) 約 69 GiB，加上 graph、buffer、
#     保留空間，載入後 GPU 約用掉 72 GiB
#   - int8 KV：一個 262,144 tokens 的完整對話約 3.6 GiB，加上狀態約 3.7 GiB
#   - 引擎本身的 RAM：載入前可用 13.9 GiB，載入後剩 5.25 GiB，約 8.7 GiB
#   - 每多一個 slot 另外要一點 RAM：3 個 checkpoint (約 118 MB) + suffix-draft 索引 (64 MiB)

param(
    [Parameter(Mandatory = $true)][string]$Model,
    [Parameter(Mandatory = $true)][string]$OutFile
)

$ErrorActionPreference = 'SilentlyContinue'

$CTX_MAX        = 262144  # 模型原生 context (訓練長度)
$PAR_MAX        = 64      # Basalt 的 max-running 上限
$GPU_USED_GIB   = 72.0    # 全部 experts 放進 GPU 時，載入後用掉的 GPU 記憶體
$GPU_NEED_GIB   = 69.0    # 只算權重
$KV_FULL_GIB    = 3.7     # 一個 262,144 tokens 對話的 int8 KV + 狀態
$SAFETY_GIB     = 2.0     # 留給 prompt 讀取和突發需求
$RAM_ENGINE_GIB = 8.7     # 引擎本身用的 RAM
$RAM_SLOT_GIB   = 0.5     # 每多一個 slot 的 RAM
$PAR_REC        = 2       # 建議的 parallel，留記憶體給同一台上的其他模型 (例如 Qwen-ASR)
$PAR_ALONE      = 4       # 單獨跑 (沒有其他模型) 時可以設到的 parallel
$RAM_KEEP_GIB   = 2.0     # Basalt 預設留給系統的 RAM (ram-reserve-mib 2048)

function Format-GiB([double]$v) { '{0:N1} GiB' -f $v }

# ---------- 偵測 ----------
$gpuName = $null; $gpuGiB = 0.0; $cc = $null
$smi = & nvidia-smi --query-gpu=name,memory.total,compute_cap --format=csv,noheader,nounits 2>$null
foreach ($line in @($smi)) {
    $f = $line -split ',\s*'
    if ($f.Count -ge 3 -and $f[1] -match '^\d+$') {
        $gpuName = $f[0]; $gpuGiB = [double]$f[1] / 1024; $cc = $f[2]; break
    }
}
$integrated = ($cc -eq '12.1') -or ($gpuName -match 'Spark|GB10')

$os = Get-CimInstance Win32_OperatingSystem
$ramTotal = [double]$os.TotalVisibleMemorySize / 1MB
$ramFree  = [double]$os.FreePhysicalMemory / 1MB

# basalt 正在執行時，它用掉的 RAM (大多是 page-locked，不算在 working set 裡) 要加回來，
# 才是啟動前的可用量；用實測的引擎 RAM 估計
$runningGiB = 0.0
if (Get-Process basalt -ErrorAction SilentlyContinue) { $runningGiB = $RAM_ENGINE_GIB }
$ramAvail = $ramFree + $runningGiB

$modelGiB = 0.0
if (Test-Path -LiteralPath $Model) { $modelGiB = (Get-Item -LiteralPath $Model).Length / 1GB }

function Write-Env {
    Write-Host ' 本機環境'
    Write-Host ('=' * 60)
    if ($gpuName) {
        $kind = if ($integrated) { '內建 GPU，記憶體是系統配置給 GPU 的部分' } else { '獨立顯卡' }
        Write-Host (' GPU：{0}' -f $gpuName)
        Write-Host ('      {0}；GPU 記憶體 {1}，compute {2}' -f $kind, (Format-GiB $gpuGiB), $cc)
    } else {
        Write-Host ' GPU：偵測不到'
    }
    Write-Host (' RAM：Windows 可用 {0}，目前空閒 {1}' -f (Format-GiB $ramTotal), (Format-GiB $ramFree))
    if ($runningGiB -gt 0.5) {
        Write-Host ('      basalt 正在執行，計算時把它約 {0} 的 RAM 加回來 (當作 {1} 可用)' -f (Format-GiB $runningGiB), (Format-GiB $ramAvail))
    }
    if ($modelGiB -gt 0) { Write-Host (' 模型檔：{0} ({1})' -f (Split-Path -Leaf $Model), (Format-GiB $modelGiB)) }
    Write-Host ''
}

# ======================================================================
# DeepSeek V4.1 Flash (Basalt 0.8.0 docs/models/deepseek41.md)
#   - context 1,024 ~ 1,048,576；fp8 KV 每個位置 920 bytes (1M 約 0.97 GiB，含其他 cache)
#   - 快取超過可用記憶體一半會被拒絕，四分之一以上會警告
#   - experts 依序放 GPU、RAM，剩下的執行時從模型檔 (SSD) 讀
#   - 模型作者的測試設定是 context 131,072、1 個請求 (更長沒有實測)
# ======================================================================
if ((Split-Path -Leaf $Model) -like 'DeepSeek*') {
    $DS_CTX_MAX = 1048576
    $DS_CTX_REC = 131072
    $DS_GPU_OVERHEAD_GIB = 8.0   # dense 權重、Engram 以外的固定部分、buffer (估計)
    $DS_RAM_ENGINE_GIB   = 4.0   # 引擎本身的 host buffer (估計)

    $gpuForExperts = [math]::Max(0, $gpuGiB - $DS_GPU_OVERHEAD_GIB)
    $ramForExperts = [math]::Max(0, $ramAvail - $DS_RAM_ENGINE_GIB - $RAM_KEEP_GIB)
    $fromSsd = [math]::Max(0, $modelGiB - $gpuForExperts - $ramForExperts)

    $ctx = $DS_CTX_REC; $par = 1; $maxPar = 4; $notes = @()
    if (-not $gpuName) {
        $notes += '偵測不到 NVIDIA GPU，先用保守的預設值。請確認驅動已安裝。'
    }
    if ($fromSsd -gt 1) {
        $notes += ('GPU 約放 {0}、RAM 約放 {1} 的 experts，剩下約 {2} 每次要用時從 SSD 讀。' -f (Format-GiB $gpuForExperts), (Format-GiB $ramForExperts), (Format-GiB $fromSsd))
        $notes += '速度主要看 SSD 讀取速度；模型請放在最快的 NVMe SSD 上。'
        $notes += '每個請求會用到不同的 experts，同時跑多個會互相搶 SSD，所以建議 1；這台最多約 4。'
    } else {
        $notes += '全部 experts 放得進 GPU 和 RAM。'
        $maxPar = 8; $par = 2
        $notes += 'KV 很小，記憶體不是瓶頸；建議 2，最多約 8。'
    }
    $notes += ('Context 建議 {0:N0}：模型作者用這個長度測試過。KV 很小，要開到 1,048,576 也可以，但很長的 prompt 讀取會很久。' -f $DS_CTX_REC)
    $notes += '這個模型只有文字，沒有圖片和影片輸入。'

    $line = '=' * 60
    Write-Host ''
    Write-Host $line
    Write-Host ' 引擎與模型的上限'
    Write-Host $line
    Write-Host (' 併發 (parallel / max-running)：Basalt 支援 1 ~ {0}，預設 1。' -f $PAR_MAX)
    Write-Host '   每個 slot 都能用到完整 context；併發只在多人或多個程式同時呼叫時有用。'
    Write-Host (' Context 長度 (max-context)：DeepSeek V4.1 Flash 最長 {0:N0} tokens。' -f $DS_CTX_MAX)
    Write-Host '   KV 用 fp8，每個 token 約 920 bytes：131,072 約 0.11 GiB，1,048,576 約 0.97 GiB。'
    Write-Host ''
    Write-Env
    Write-Host ' 建議'
    Write-Host $line
    foreach ($n in $notes) { Write-Host (' - ' + $n) }
    Write-Host (' => context {0:N0}，parallel {1} (這台最多約 {2})' -f $ctx, $par, $maxPar)
    Write-Host $line
    [IO.File]::WriteAllText($OutFile, ('{0},{1},{2}' -f $ctx, $par, $maxPar))
    exit 0
}

# ======================================================================
# Hy4.1-flash (Basalt 0.12.0 docs/models/hy41-flash.md、hy4-flash.md)
#   - NVFP4：同大小的模型檔在 96 GB 顯卡上載入後實測約 86 GiB (別人的實測，不是 RTX Spark)
#   - Engram 表 59 GiB 留在模型檔，執行時從 SSD 讀，不佔 RAM
#   - int8 KV 每個位置約 9.2 KB (131,072 約 1.1 GiB)，KV pool 只夠一個滿長度的對話，由所有 slot 共用
#   - KV 變大時 experts 會讓出 GPU 記憶體，改放 RAM
# ======================================================================
if ((Split-Path -Leaf $Model) -like 'Hy4.1*') {
    $HY_CTX_MAX = 1048576
    $HY_GPU_GIB = 86.0
    $ctx = 131072; $par = 1; $maxPar = 4; $notes = @()
    if (-not $gpuName) {
        $notes += '偵測不到 NVIDIA GPU，先用保守的預設值。請確認驅動已安裝。'
    } elseif ($gpuGiB -ge ($HY_GPU_GIB + $SAFETY_GIB)) {
        $notes += ('全部 experts 應該放得進 GPU：載入約用 {0}，約剩 {1} 給 KV。' -f (Format-GiB $HY_GPU_GIB), (Format-GiB ($gpuGiB - $HY_GPU_GIB)))
        $notes += '剩下的空間不多，不建議再同時跑其他模型 (例如 Qwen-ASR)。'
    } else {
        $maxPar = 1
        $notes += ('GPU 放不下全部 experts (約需 {0})，其餘會放在 RAM，RAM 不夠時從 SSD 讀，速度會變慢。' -f (Format-GiB $HY_GPU_GIB))
    }
    $notes += 'Context 建議 131,072：KV 約 1.1 GiB。開到 1,048,576 約 9.0 GiB，會把一部分 experts 擠到 RAM，速度變慢。'
    $notes += 'Parallel 建議 1：所有 slot 共用一個 max-context 大小的 KV pool，開多個也不會有更多 context。'
    $notes += '支援圖片，沒有影片輸入。Engram 表 (59 GiB) 執行時從 SSD 讀，模型請放在最快的 NVMe SSD 上。'

    $line = '=' * 60
    Write-Host ''
    Write-Host $line
    Write-Host ' 引擎與模型的上限'
    Write-Host $line
    Write-Host (' 併發 (parallel / max-running)：Basalt 支援 1 ~ {0}，預設 1。' -f $PAR_MAX)
    Write-Host '   併發只在多人或多個程式同時呼叫時有用，不會讓單一對話變快。'
    Write-Host (' Context 長度 (max-context)：Hy4.1-flash 最長 {0:N0} tokens。' -f $HY_CTX_MAX)
    Write-Host ''
    Write-Env
    Write-Host ' 建議'
    Write-Host $line
    foreach ($n in $notes) { Write-Host (' - ' + $n) }
    Write-Host (' => context {0:N0}，parallel {1} (這台最多約 {2})' -f $ctx, $par, $maxPar)
    Write-Host $line
    [IO.File]::WriteAllText($OutFile, ('{0},{1},{2}' -f $ctx, $par, $maxPar))
    exit 0
}

# ---------- 計算 ----------
$ctx = $CTX_MAX; $par = 1; $maxPar = 1; $notes = @()

if (-not $gpuName) {
    $notes += '偵測不到 NVIDIA GPU，先用保守的預設值。請確認驅動已安裝。'
} elseif ($gpuGiB -ge ($GPU_USED_GIB + $KV_FULL_GIB + $SAFETY_GIB)) {
    # 全部 experts 都放得進 GPU (RTX Spark 的 GPU 記憶體配置、或大顯卡)
    $spare  = $gpuGiB - $GPU_USED_GIB - $SAFETY_GIB
    $gpuPar = [math]::Max(1, [math]::Floor($spare / $KV_FULL_GIB))
    $ramPar = [math]::Max(1, 1 + [math]::Floor(($ramAvail - $RAM_ENGINE_GIB - $RAM_KEEP_GIB) / $RAM_SLOT_GIB))
    $maxPar = [math]::Min([math]::Min($gpuPar, $ramPar), $PAR_MAX)
    $par    = [math]::Min($PAR_REC, $maxPar)
    $notes += ('全部 experts 都放得進 GPU，載入後約剩 {0} 可給 KV。' -f (Format-GiB ($gpuGiB - $GPU_USED_GIB)))
    $notes += ('每個 262,144 tokens 的完整對話約 {0}，GPU 記憶體最多夠 {1} 個對話同時用到滿長度。' -f (Format-GiB $KV_FULL_GIB), $gpuPar)
    $notes += ('RAM：引擎本身約用 {0}，每多一個 slot 約再 {1}，RAM 最多夠 {2} 個 slot。' -f (Format-GiB $RAM_ENGINE_GIB), (Format-GiB $RAM_SLOT_GIB), $ramPar)
    $notes += ('兩者取小，這台最多約 {0} 個；建議 {1}，留記憶體給其他模型 (例如 Qwen-ASR) 和其他程式。' -f $maxPar, $par)
    if ($gpuPar -ge $PAR_ALONE) {
        $notes += ('單獨跑 (沒有同時開其他模型) 時，parallel 可以設到 {0}。' -f $PAR_ALONE)
    }
} elseif (($gpuGiB + [math]::Max(0, $ramAvail - $RAM_ENGINE_GIB - $RAM_KEEP_GIB)) -ge $GPU_NEED_GIB) {
    # GPU 放不下全部 experts，其餘放 RAM (例如 32 GB 顯卡 + 大 RAM)
    $maxPar = [math]::Max(1, [math]::Min($PAR_MAX, [math]::Floor(($gpuGiB * 0.25) / $KV_FULL_GIB)))
    $par = 1
    if ($gpuGiB -lt 24) { $ctx = 65536 }
    $notes += 'GPU 放不下全部 experts，其餘會放在 RAM，速度取決於 RAM 和 PCIe 頻寬。'
    $notes += '每多一個 slot 都要從 GPU 的 expert cache 借空間，會讓單一對話變慢，所以建議 1。'
} else {
    # GPU + RAM 都不夠，experts 要從 SSD 讀
    $ctx = 65536; $par = 1; $maxPar = 1
    $notes += 'GPU 和 RAM 加起來放不下這個模型，部分 experts 會從 SSD 讀，速度會很慢。'
    $notes += '建議關掉其他程式釋放記憶體，或改用更小的模型。'
}
if ($integrated) {
    $notes += 'RTX Spark 的 GPU 記憶體是 NVIDIA 控制台的配置量；Windows 只看得到剩下的 RAM，RAM 吃緊時系統會變慢。'
}

# ---------- 輸出 ----------
$line = '=' * 60
Write-Host ''
Write-Host $line
Write-Host ' 引擎與模型的上限'
Write-Host $line
Write-Host (' 併發 (parallel / max-running)：Basalt 支援 1 ~ {0}，預設 1。' -f $PAR_MAX)
Write-Host '   每個 slot 都能用到完整 context；多個 slot 共用一個 KV pool，用到才配置。'
Write-Host '   併發只在多人或多個程式同時呼叫時有用，不會讓單一對話變快。'
Write-Host (' Context 長度 (max-context)：Qwen3.8-Flash-Next 原生 {0:N0} tokens。' -f $CTX_MAX)
Write-Host '   超過要開 YaRN (rope-scaling)，會改變所有位置的計算，短 prompt 也受影響，不建議。'
Write-Host ('   KV 用 int8 時，一個 {0:N0} tokens 的對話約 {1}；長度越短用越少。' -f $CTX_MAX, (Format-GiB $KV_FULL_GIB))
Write-Host ''
Write-Host ' 本機環境'
Write-Host $line
if ($gpuName) {
    $kind = if ($integrated) { '內建 GPU，記憶體是系統配置給 GPU 的部分' } else { '獨立顯卡' }
    Write-Host (' GPU：{0}' -f $gpuName)
    Write-Host ('      {0}；GPU 記憶體 {1}，compute {2}' -f $kind, (Format-GiB $gpuGiB), $cc)
} else {
    Write-Host ' GPU：偵測不到'
}
Write-Host (' RAM：Windows 可用 {0}，目前空閒 {1}' -f (Format-GiB $ramTotal), (Format-GiB $ramFree))
if ($runningGiB -gt 0.5) {
    Write-Host ('      basalt 正在執行，計算時把它約 {0} 的 RAM 加回來 (當作 {1} 可用)' -f (Format-GiB $runningGiB), (Format-GiB $ramAvail))
}
if ($modelGiB -gt 0) { Write-Host (' 模型檔：{0} ({1})' -f (Split-Path -Leaf $Model), (Format-GiB $modelGiB)) }
Write-Host ''
Write-Host ' 建議'
Write-Host $line
foreach ($n in $notes) { Write-Host (' - ' + $n) }
Write-Host (' => context {0:N0}，parallel {1} (這台最多約 {2})' -f $ctx, $par, $maxPar)
Write-Host $line

[IO.File]::WriteAllText($OutFile, ('{0},{1},{2}' -f $ctx, $par, $maxPar))
