# 2-download.cmd 呼叫：用 curl 從 Hugging Face 下載一個大檔案，可以續傳。
#
# 為什麼不用 hf download：超過 50 GB 的檔案 hf 只能走 Xet，它一陣一陣地寫，進度看起來像卡住，
# 而且中斷後會重新開一個暫存檔從頭下載。直接用 curl 抓 resolve 網址 (會轉到 CDN)
# 速度穩定，也支援 Range，中斷後重跑會從 <檔名>.part 接著下載。
#
# 下載完會比對檔案大小和 Hugging Face 公布的 SHA-256，對了才改成正式檔名。
# 結束代碼：0 = 完成，1 = 失敗 (重跑會續傳)。

param(
    [Parameter(Mandatory = $true)][string]$Repo,
    [Parameter(Mandatory = $true)][string]$File,
    [Parameter(Mandatory = $true)][string]$Dir,
    [switch]$SkipHash
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$target = Join-Path $Dir $File
$part   = $target + '.part'
$url    = "https://huggingface.co/$Repo/resolve/main/$File"
$auth   = @()
if ($env:HF_TOKEN) { $auth = @('-H', "Authorization: Bearer $($env:HF_TOKEN)") }

# ---------- 檔案資訊 (大小、SHA-256) ----------
$size = $null; $sha = $null
try {
    $headers = @{}
    if ($env:HF_TOKEN) { $headers['Authorization'] = "Bearer $($env:HF_TOKEN)" }
    $info = Invoke-RestMethod -Method Post -Headers $headers -Body @{ paths = $File } `
            -Uri "https://huggingface.co/api/models/$Repo/paths-info/main"
    $entry = @($info) | Where-Object { $_.path -eq $File } | Select-Object -First 1
    if ($entry) {
        $size = [int64]$entry.size
        if ($entry.lfs -and $entry.lfs.oid) { $sha = ([string]$entry.lfs.oid).ToUpper() }
    }
} catch {
    Write-Host ('  [警告] 讀不到檔案資訊 ({0})，下載完無法驗證大小和 SHA-256。' -f $_.Exception.Message)
}

if (Test-Path -LiteralPath $target) {
    if ($size -and (Get-Item -LiteralPath $target).Length -ne $size) {
        Write-Host ('  [錯誤] {0} 已存在但大小不對，請刪除後重新下載。' -f $target)
        exit 1
    }
    Write-Host ('  已經下載過: {0}' -f $target)
    exit 0
}

if ($size) {
    $have = 0
    if (Test-Path -LiteralPath $part) { $have = (Get-Item -LiteralPath $part).Length }
    if ($have -gt $size) { Remove-Item -LiteralPath $part -Force; $have = 0 }
    if ($have -gt 0) {
        Write-Host ('  續傳：已有 {0:N1} / {1:N1} GiB' -f ($have / 1GB), ($size / 1GB))
    } else {
        Write-Host ('  大小 {0:N1} GiB' -f ($size / 1GB))
    }
}

# ---------- 下載 (斷線自動重試並續傳) ----------
$maxTries = 30
for ($try = 1; $try -le $maxTries; $try++) {
    if ($size -and (Test-Path -LiteralPath $part) -and (Get-Item -LiteralPath $part).Length -eq $size) { break }
    # -C - 從 .part 現有長度接著下載；連續 60 秒低於 1 MB/s 就當作卡住，重新連線
    & curl.exe -fL -C - --retry 5 --retry-delay 5 --retry-all-errors `
        --speed-limit 1048576 --speed-time 60 @auth -o $part $url
    $rc = $LASTEXITCODE
    if ($rc -eq 0) {
        if (-not $size) { break }
        if ((Get-Item -LiteralPath $part).Length -eq $size) { break }
    }
    if ($rc -eq 22) {
        Write-Host '  [錯誤] 伺服器拒絕下載 (HTTP 錯誤)。如果是需要登入的模型，請先設定環境變數 HF_TOKEN。'
        exit 1
    }
    if ($try -lt $maxTries) {
        Write-Host ('  連線中斷或太慢 (curl {0})，10 秒後續傳 ({1}/{2})...' -f $rc, $try, $maxTries)
        Start-Sleep -Seconds 10
    }
}

if (-not (Test-Path -LiteralPath $part)) { Write-Host '  [錯誤] 下載失敗。'; exit 1 }
$got = (Get-Item -LiteralPath $part).Length
if ($size -and $got -ne $size) {
    Write-Host ('  [錯誤] 下載未完成：{0:N0} / {1:N0} bytes。重跑會續傳。' -f $got, $size)
    exit 1
}

# ---------- 驗證 ----------
if ($sha -and -not $SkipHash) {
    Write-Host ('  驗證 SHA-256 (要讀完整個檔案，約需幾分鐘)...')
    $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $part).Hash
    if ($h -ne $sha) {
        Write-Host '  [錯誤] SHA-256 不符，檔案損壞。已刪除，請重新下載。'
        Remove-Item -LiteralPath $part -Force
        exit 1
    }
    Write-Host '  SHA-256 正確。'
}

Move-Item -LiteralPath $part -Destination $target
exit 0
