# Basalt RTX Spark Scripts

在 Windows 上一鍵安裝 [Basalt](https://github.com/jesdga95/basalt) 推論引擎、下載模型並啟動，適用於 RTX Spark（Windows on Arm）和搭配 Blackwell 顯卡的 Windows x64 電腦。可以下載的模型：

- [klee100/Qwen3.8-Flash-Next-Uncensored-Basalt](https://huggingface.co/klee100/Qwen3.8-Flash-Next-Uncensored-Basalt)（DQ8、DQ6_K，支援圖片和影片）
- [disillusioned/DeepSeek-V4.1-Flash-1214-abliterated-Basalt-128G](https://huggingface.co/disillusioned/DeepSeek-V4.1-Flash-1214-abliterated-Basalt-128G)（只有文字，需要 Basalt 0.8.0 以上）
- [nokeepai/Hy4.1-flash-Unbound-v1.0-Basalt](https://huggingface.co/nokeepai/Hy4.1-flash-Unbound-v1.0-Basalt)（支援圖片，沒有影片，需要 Basalt 0.12.0 以上）
- [Provider/Hy4.1-flash-Uncensored-Basalt](https://huggingface.co/Provider/Hy4.1-flash-Uncensored-Basalt)（NVFP4，內含 DFly2.1 加速，支援圖片，沒有影片，需要 Basalt 0.12.0 以上）

需要語音轉文字的話，可以搭配 [Qwen-ASR-Server](https://github.com/eavictor/Qwen-ASR-Server)，在同一台 RTX Spark 上一起跑（見[配套的語音服務](#配套的語音服務)）。

| 腳本 | 用途 |
|---|---|
| `1-install.cmd` | 下載最新的 Basalt release（自動判斷 x64 / ARM64），裝到 `basalt\`，建立 Python 環境，安裝影片輸入要用的 FFmpeg，沒有 cuBLAS 就自動下載，並把 `basalt\bin`、`ffmpeg\bin`、`cuda\bin` 加入使用者 PATH |
| `2-download.cmd` | 下載模型到 `models\`，可以選一個或多個，中斷後重跑會續傳 |
| `3-start.cmd` | 啟動伺服器；第一次執行時選擇模型、產生 `basalt_config.json`，並在桌面建立捷徑 |
| `4-uninstall.cmd` | 解除安裝：移除上面裝的東西、PATH、捷徑、防火牆規則和 CUDA Toolkit；保留模型和顯示卡驅動 |

## 需求

- Windows 10 1903 以上（x64），或 Windows 11 on Arm（RTX Spark / N1X）
- NVIDIA Blackwell GPU：x64 需要 RTX 50 系列等 sm_120 顯卡；ARM64 是 RTX Spark 內建 GPU（sm_121）
- NVIDIA 驅動：x64 用 R580 以上的新版驅動；ARM64 需要 R616 以上
- CUDA 13 的 cuBLAS（`cublas64_13.dll`、`cublasLt64_13.dll`）。**不用自己裝 CUDA Toolkit**：沒有的話 `1-install.cmd` 會自動下載
- 磁碟空間：Qwen 每個約 123 GiB，DeepSeek 約 212 GiB，Hy4.1-flash 每個約 146～148 GiB，全部約 752 GiB
- 網路連線（GitHub、Hugging Face、astral.sh）

`curl.exe`、`tar.exe` 和 PowerShell 是 Windows 內建的。`uv`、FFmpeg 和 cuBLAS 如果還沒裝，`1-install.cmd` 會自動安裝。

## 使用方式

先把整個資料夾放在空間夠大的磁碟上，模型會下載到這個資料夾裡。

### 1. 安裝 Basalt

```powershell
.\1-install.cmd
```

- 判斷 CPU 架構，下載對應的 `basalt-vX.Y.Z-windows-x64.zip` 或 `basalt-vX.Y.Z-windows-arm64.zip`
- 裝到 `.\basalt\`，在裡面建立 Python 環境 `.venv`：release 附 `pyproject.toml` 時用 `uv sync`，只附 `requirements.txt` 時（例如 v0.7.3）用 `uv venv` 加 `uv pip install`
- 下載 [BtbN](https://github.com/BtbN/FFmpeg-Builds) 的 FFmpeg 9.1 shared build 到 `.\ffmpeg\`，依架構選 `win64` 或 `winarm64`，影片輸入會用到（見[圖片與影片輸入](#圖片與影片輸入)）
- 找 cuBLAS 13：依序看 PATH、CUDA Toolkit（`%CUDA_PATH%`、`bin\arm64` / `bin\x64`）、`.\cuda\bin`，而且會檢查 DLL 是不是這台電腦的架構（ARM64 電腦不能用 x64 的 DLL）。都沒有就從 [NVIDIA 的 CUDA redist](https://developer.download.nvidia.com/compute/cuda/redist/) 下載最新 CUDA 13 的 `libcublas` 和 `cuda_cudart`（ARM64 約 215 MB、x64 約 370 MB，比整個 Toolkit 小很多），驗證 SHA-256 後放到 `.\cuda\bin`
- 把 `.\basalt\bin`、`.\ffmpeg\bin` 和 cuBLAS 的資料夾（通常是 `.\cuda\bin`）加入使用者 PATH（要開新的命令列視窗才會生效）。`3-start.cmd` 啟動時也會自己把 `.\cuda\bin` 放到最前面
- 最後檢查 GPU、驅動、cuBLAS 和 Python 環境：新版 Basalt 用內建的 `basalt doctor`，舊版沒有這個指令，就由腳本自己檢查

要更新時再執行一次：已經是最新版就跳過下載，有新版就換掉 `basalt\`。**更新前要先關掉正在執行的伺服器**，不然檔案被鎖住換不掉；腳本會在下載前檢查，basalt 還在跑就直接停止，不會動到任何檔案。要強制重裝的話：

```powershell
.\1-install.cmd /force
```

### 2. 下載模型

```powershell
.\2-download.cmd
```

| 選項 | 檔案 | 大小 | 說明 |
|---|---|---:|---|
| 1（預設） | `Qwen3.8-FN-Uncensored-NVFP4-DQ8.basalt` | 123.3 GiB | 精度較高，速度較慢。輸入：文字、圖片、影片。Context：262,144 |
| 2 | `Qwen3.8-FN-Uncensored-NVFP4-DQ6_K.basalt` | 122.6 GiB | 精度略低，速度較快。輸入：文字、圖片、影片。Context：262,144 |
| 3 | `DeepSeek-V4.1-Flash-1214-abliterated-Mix-128G.basalt` | 211.9 GiB | 部分 experts 從 SSD 讀取，速度較慢。輸入：文字。Context：1,048,576。Basalt 0.8.0 以上 |
| 4 | `Hy4.1-flash-Unbound-v1.0-NKQ-NVFP4.basalt` | 146.3 GiB | 拒答率較低，GPU 記憶體約 86 GiB。輸入：文字、圖片。Context：1,048,576。Basalt 0.12.0 以上 |
| 5 | `Hy4.1-flash-Uncensored-NVFP4.basalt` | 147.9 GiB | 含 DFly2.1 加速，速度較快，GPU 記憶體約 86 GiB。輸入：文字、圖片。Context：1,048,576。Basalt 0.12.0 以上 |
| a | 全部 | 約 752 GiB | |

可以選多個，用空白或逗號分開，例如 `1 3`。不想看選單的話可以直接帶參數，例如 `.\2-download.cmd 1 3`。下載前會先檢查磁碟空間。

下載直接用 Windows 內建的 `curl.exe` 抓 Hugging Face 的檔案網址，存成 `<檔名>.part`，可以隨時 Ctrl+C 中斷，重跑就從中斷的地方接著下載；斷線或連續 60 秒低於 1 MB/s 也會自動重新連線續傳。下載完會比對大小和 Hugging Face 公布的 SHA-256（要讀完整個檔案，需要幾分鐘），對了才改成正式檔名。需要登入的模型請先設定環境變數 `HF_TOKEN`。

> 不用 `hf download` 的原因：超過 50 GB 的檔案它只能用 Xet 下載，一次寫大約 1 GB、中間會停很久，看起來像卡住，而且中斷後會從頭重新下載。

> 這些模型都已經移除安全對齊（abliterated / uncensored），會回答原版會拒絕的要求。它們是給研究用的，使用方式由你自己負責。詳情請看模型卡：[Qwen3.8](https://huggingface.co/klee100/Qwen3.8-Flash-Next-Uncensored-Basalt)、[DeepSeek](https://huggingface.co/disillusioned/DeepSeek-V4.1-Flash-1214-abliterated-Basalt-128G)、[Hy4.1-flash Unbound](https://huggingface.co/nokeepai/Hy4.1-flash-Unbound-v1.0-Basalt)、[Hy4.1-flash Uncensored](https://huggingface.co/Provider/Hy4.1-flash-Uncensored-Basalt)。

### 3. 啟動

```powershell
.\3-start.cmd
```

第一次執行時會：

1. 列出 `models\` 裡的 `.basalt` 檔讓你選（只有一個就直接用那個）
2. 偵測這台電腦的 GPU 記憶體和 RAM，說明引擎和模型的上限，並給出建議值（見下面「併發與 context 長度」）
3. 問 context 長度和 parallel 併發數，直接按 Enter 就用建議值
4. 依模型產生 `basalt_config.json`（見下表）
5. 在桌面建立「Basalt LLM」捷徑

| | Qwen3.8 Flash-Next | DeepSeek V4.1 Flash | Hy4.1-flash |
|---|---|---|---|
| 模型名稱（`alias`） | `qwen3.8-fn-uncensored` | `deepseek-v4.1-flash-abliterated` | `hy4.1-flash-unbound` 或 `hy4.1-flash-uncensored` |
| KV | `int8` | `fp8` | `int8` |
| 圖片與影片（`vision`） | `dynamic` | `off`（模型沒有） | `dynamic`（只有圖片） |
| context 上限 | 262,144 | 1,048,576 | 1,048,576 |
| context 建議 | 依記憶體算，RTX Spark 是 262,144 | 131,072（模型作者測過的長度） | 131,072 |
| Basalt 版本 | 0.7.3 以上 | 0.8.0 以上 | 0.12.0 以上 |

### 併發與 context 長度

| 項目 | 上限 | 說明 |
|---|---|---|
| parallel（`max-running`） | Basalt 支援 1～64，預設 1 | 同時處理幾個請求。每個 slot 都能用到完整 context，多個 slot 共用一個 KV pool，用到才配置。只在多人或多個程式同時呼叫時有用，不會讓單一對話變快 |
| context（`max-context`） | Qwen 原生 262,144 tokens | 超過要開 YaRN（`rope-scaling`），會改變所有位置的計算，連短 prompt 也受影響，所以腳本限制最多 262,144 |
| context（`max-context`） | DeepSeek 最長 1,048,576 tokens | fp8 KV 每個 token 約 920 bytes，1,048,576 約 0.97 GiB，記憶體不是問題，但很長的 prompt 要讀很久 |

Qwen 的建議值，算法用的是這個模型在 RTX Spark 上實際載入時 log 記下的數字：

- **GPU**：全部 experts 放進 GPU 後約用掉 72 GiB。每個 262,144 tokens 的完整對話，int8 KV 加狀態約 3.7 GiB。剩下的 GPU 記憶體夠幾個完整對話，就是 GPU 的上限。
- **RAM**：引擎本身約用 8.7 GiB，每多一個 slot 約再用 0.5 GiB。剩下的 RAM 夠幾個 slot，就是 RAM 的上限。如果偵測時伺服器正在跑，會把它用掉的 RAM 加回來再算。
- **建議值**：兩個上限取小的那個當作「這台最多」，parallel 建議 2（這台最多只有 1 時就是 1），留記憶體給同一台上的其他模型，例如 [Qwen-ASR-Server](#配套的語音服務)。單獨跑、沒有同時開其他模型時，RTX Spark 可以設到 4；如果 3-start 警告超過估計上限，代表當下空閒的 RAM 偏少，仍然可以用。GPU 放不下全部 experts 時，parallel 建議 1；連 RAM 都不夠時，context 建議降到 65,536。

以 96 GiB GPU 記憶體、Windows 可用 RAM 約 30 GiB 的 RTX Spark 為例：GPU 夠 5 個完整對話，RAM 大約夠 3 個（看其他程式用掉多少），建議 context 262,144、parallel 2。

DeepSeek 的建議值：模型 212 GiB，RTX Spark 的 GPU 記憶體和 RAM 加起來放不下，腳本會估計大約多少 experts 要從 SSD 讀（RTX Spark 約 120 GiB）。每個請求用到的 experts 不同，同時跑多個會互相搶 SSD，所以 parallel 建議 1、最多約 4；context 建議 131,072。速度主要看 SSD，模型請放在最快的 NVMe 上。

Hy4.1-flash 的建議值：context 131,072、parallel 1。NVFP4 版載入約用 86 GiB（同大小的模型檔在別的 96 GB 顯卡上的實測，RTX Spark 沒有實測過），96 GiB 放得下，但剩下的空間不多，不建議和 [Qwen-ASR-Server](#配套的語音服務) 一起跑。所有 slot 共用一個 `max-context` 大小的 KV pool。context 開到 1,048,576 時 KV 約 9.0 GiB，會把一部分 experts 擠到 RAM，速度變慢。

輸入 context 時可以寫 `128k`（等於 131,072）。parallel 輸入超過估計上限時會警告，但還是可以用。

之後雙擊捷徑或執行 `3-start.cmd` 就會直接啟動。要換模型的話執行：

```powershell
.\3-start.cmd /select
```

會重新選擇模型、重寫設定檔並重建捷徑。

console 出現 `loaded` 就代表模型載入完成。瀏覽器不會自動打開，要用網頁介面時自己開：

- 網頁介面：<http://127.0.0.1:8080/>
- OpenAI 相容 API：`http://127.0.0.1:8080/v1`，模型名稱是 `qwen3.8-fn-uncensored`
- API 文件：<http://127.0.0.1:8080/docs>

關閉視窗或按 Ctrl+C 會停止伺服器。

### 區網使用

預設 `host` 是 `0.0.0.0`，同一個區網的其他電腦也能連。啟動時視窗會列出這台電腦的區網 IP，其他電腦把網址裡的 `127.0.0.1` 換成那個 IP，例如 `http://192.168.1.20:8080/v1`，再帶上 API key 就能用。

- **防火牆**：Windows 防火牆預設會擋連入。`3-start.cmd` 第一次啟動時會問要不要新增規則 `Basalt-LLM-TCP-8080`，會跳出系統管理員確認視窗。這條規則只允許 TCP 8080 連入，而且只套用在私人和網域網路。之後啟動就不會再問。
- **公用網路連不到**：如果目前的網路是「公用網路」，規則不會套用，啟動時也會提示。家裡或公司的網路請到 設定 > 網路和網際網路，把網路設定檔改成「私人網路」。
- **Windows 跳出「允許存取」視窗**：第一次啟動時，Windows 可能會問要不要讓 `python.exe` 或 `basalt.exe` 在網路上通訊。只勾「私人網路」即可。
- **只想讓本機用**：把 `basalt_config.json` 的 `host` 改成 `127.0.0.1`，或把 `3-start.cmd` 開頭的 `HOST` 改掉。
- **刪除防火牆規則**：用系統管理員身分執行下面的指令。

```powershell
netsh advfirewall firewall delete rule name=Basalt-LLM-TCP-8080
```

區網裡任何人只要有 API key 就能用這個模型，key 不要外流。不建議直接開放到網際網路，例如在路由器設定 port forwarding。

### API key

第一次啟動時，`3-start.cmd` 會產生一組隨機 API key，存在 `api_key.txt`。之後每次啟動都用 `--api-key-file` 帶入這個 key，並在視窗裡顯示出來，方便複製。

- **網頁介面**：第一次打開時會要求輸入 key，貼上後瀏覽器會記住
- **API 客戶端**：在請求加上標頭 `Authorization: Bearer <key>` 或 `x-api-key: <key>`。在 OpenAI SDK 裡，key 填在 `api_key` 參數
- **換 key**：刪除 `api_key.txt` 後重新啟動，會產生新的 key
- **用自己的 key**：把 key 寫在 `api_key.txt` 的第一行

Basalt 的 API key 只能從命令列給，不能寫在 `basalt_config.json` 裡，所以存在獨立的檔案。

### 圖片與影片輸入

`3-start.cmd` 產生的設定檔有 `"vision": "dynamic"`，所以圖片和影片輸入都是開的。

- **圖片**：不需要 FFmpeg，用的是 Basalt 自己的編碼器。`dynamic` 模式在主 GPU 上編碼，跟 expert cache 借空間，用完就還，平時不佔 VRAM。每張圖最大 32 MiB、64 megapixels。
- **影片**：需要 FFmpeg 6～9 的 shared DLL（例如 `avformat-63.dll`），而且要放在 `basalt.exe` 旁邊或 PATH 裡；Basalt 的 release 不附這些 DLL。`1-install.cmd` 會裝 FFmpeg 9.1 到 `ffmpeg\`，`3-start.cmd` 啟動時也會把 `ffmpeg\bin` 放到 PATH 最前面。影片最大 1 GiB，預設每秒取 2 格（4～768 格），不讀聲音。
- **RTX Spark 要用 ARM64 版 FFmpeg**：ARM64 的 Basalt 載入不了 x64 的 DLL。另外，BtbN 的 Windows ARM64 版要 9.x 才有 NVDEC（GPU 解碼），8.1 只能用 CPU 解碼，所以腳本用的是 9.1。
- **確認影片可用**：啟動後 console 會印出 `video  on, FFmpeg 9 (...)`。如果是 `video  off`，後面會寫原因。

用 OpenAI API 傳圖片或影片的寫法：

```json
{"type": "image_url", "image_url": {"url": "data:image/png;base64,..."}}
{"type": "video_url", "video_url": {"url": "data:video/mp4;base64,..."}}
```

不需要圖片和影片的話，把 `3-start.cmd` 開頭的 `VISION` 改成 `off`，或把設定檔裡的 `vision` 改成 `off`。

## 配套的語音服務

[Qwen-ASR-Server](https://github.com/eavictor/Qwen-ASR-Server) 是語音轉文字的 API（相容 OpenAI 格式，預設 port 8081），可以和 Basalt 在同一台 RTX Spark 上一起跑。它是另一個專案，安裝和使用方式請看它的 README。

要不要一起跑，差別在 Basalt 的 parallel（以 Qwen DQ8、96 GiB GPU 記憶體估算）：

| 跑法 | parallel | GPU 記憶體最高約 |
|---|---|---|
| 只跑 Basalt | 可以設到 4 | 87 GiB |
| 和 Qwen-ASR-Server 一起跑 | 2（預設） | 88 GiB，其中語音服務轉錄時約 8.3 GiB |

一起跑又設到 4 的話，最高約 95 GiB，幾乎沒有餘裕。要改 parallel，就改 `basalt_config.json` 的 `max-running`，再重新啟動 `3-start.cmd`。

## 解除安裝

```powershell
.\4-uninstall.cmd
```

先列出會移除的東西，按 `y` 才會動手（`4-uninstall.cmd /y` 不詢問）。basalt 正在執行時會拒絕，請先關掉 `3-start.cmd` 的視窗。

| 會移除 | 說明 |
|---|---|
| `basalt\`、`ffmpeg\`、`cuda\` | 1-install 裝的程式（含 Python 環境） |
| `basalt_config.json`、`api_key.txt`、`basalt_config.totals*.json` | 設定、API key、使用量統計 |
| `%USERPROFILE%\.cache\basalt` | Basalt 的快取和 log |
| 桌面捷徑 | 「Basalt LLM」（舊版的「Basalt Qwen3.8-FN Uncensored」也會刪） |
| 使用者 PATH | 這個資料夾底下的路徑（`basalt\bin`、`ffmpeg\bin`、`cuda\bin`），以及 CUDA Toolkit 的路徑 |
| 防火牆規則 `Basalt-LLM-TCP-*` | 需要系統管理員 |
| NVIDIA CUDA Toolkit | 系統安裝的「NVIDIA CUDA …」和隨附的 Nsight 工具，連同殘留資料夾、`CUDA_PATH` 環境變數和系統 PATH 裡的路徑。需要系統管理員，可能要幾分鐘 |

需要系統管理員的部分會跳出 UAC 視窗，按「否」的話只會略過那些項目，之後可以再執行一次。

**會保留**：

- `models\`：模型很大，請自己確認後再刪
- NVIDIA 顯示卡驅動程式（包括 HD 音訊、NVIDIA App、PhysX）：腳本只認名稱是「NVIDIA CUDA」和 Nsight 的套件，驅動一律排除
- `uv`：可能還有其他程式在用
- 這些腳本本身。全部刪掉的話，跑完解除安裝後直接刪整個資料夾就好
## 預設設定

`3-start.cmd` 產生的 `basalt_config.json`：

```json
{
  "version": 2,
  "models": [
    {
      "model": "models/Qwen3.8-FN-Uncensored-NVFP4-DQ8.basalt",
      "alias": "qwen3.8-fn-uncensored",
      "max-context": 262144,
      "max-running": 2,
      "kv": "int8",
      "vision": "dynamic"
    }
  ],
  "server": { "host": "0.0.0.0", "port": 8080, "open": false }
}
```

| 設定 | 值 | 說明 |
|---|---|---|
| `max-context` | 262144 | context 長度。超過 32,768 時 Basalt 用 elastic KV，用到才配置記憶體 |
| `max-running` | 2 | parallel：同時處理的請求數 |
| `kv` | `int8` | KV cache 格式，記憶體只要 `fp16` 的一半。想要最高精度可以改成 `fp16` |
| `vision` | `dynamic` | 圖片與影片輸入，`off` 關閉（見[圖片與影片輸入](#圖片與影片輸入)） |
| `host` | `0.0.0.0` | 區網也能連，需要 API key（見[區網使用](#區網使用)）。改成 `127.0.0.1` 就只有本機能連 |
| `open` | `false` | 載入完成後不自動打開網頁。改成 `true` 會自動打開 |

可以直接編輯 `basalt_config.json`，下次啟動就會套用。執行 `3-start.cmd /select` 會重新偵測、重新問 context 和 parallel，然後覆蓋它。其他預設值寫在 `3-start.cmd` 開頭的 `KV`、`PORT`、`HOST`、`VISION`；`MAX_CONTEXT`、`MAX_RUNNING` 只在偵測失敗時當作建議值。其他設定請看 [Basalt configuration](https://github.com/jesdga95/basalt/blob/main/docs/configuration/index.md)。

## 資料夾結構

```
Basalt-RTX-Spark-Scripts\
├─ 1-install.cmd
├─ 2-download.cmd
├─ 3-start.cmd
├─ 4-uninstall.cmd
├─ README.md
├─ basalt_config.json   ← 3-start.cmd 產生
├─ api_key.txt          ← 3-start.cmd 產生（API key，不要外流）
├─ basalt\              ← 1-install.cmd 安裝（含 bin\、.venv\、VERSION.txt）
├─ tools\
│  ├─ recommend.ps1     ← 3-start.cmd 第一次執行時用來偵測環境、給建議值
│  ├─ install-cuda.ps1  ← 1-install.cmd 用來找或下載 cuBLAS
│  ├─ hf-download.ps1   ← 2-download.cmd 用來下載模型（curl，可續傳）
│  └─ uninstall.ps1     ← 4-uninstall.cmd 用
├─ ffmpeg\              ← 1-install.cmd 安裝（影片輸入用）
├─ cuda\                ← 1-install.cmd 下載的 cuBLAS（電腦沒有 CUDA Toolkit 時才有）
└─ models\              ← 2-download.cmd 下載
```

## 常見問題

- **找不到 cuBLAS**：重新執行 `1-install.cmd`，它會自動下載。如果下載失敗（例如連不到 developer.download.nvidia.com），也可以手動安裝 CUDA 13 Toolkit（ARM64 要 13.4 以上），再執行一次 `1-install.cmd`，它會找到並加進 PATH。
- **RTX Spark 記憶體不夠**：模型約 123 GiB，而 RTX Spark 的 CPU 和 GPU 共用記憶體。放不下的 experts 會改從 SSD 讀，速度會變慢。可以關掉其他程式，或把 `max-context` 調小。NVIDIA 控制台裡的 GPU 記憶體分配（carve-out）也會影響效能。
- **RTX Spark 螢幕關閉或進入睡眠後變慢**：Modern Standby 會把 GPU 記憶體移到 RAM 和分頁檔。長時間跑的時候，請在電源設定裡關閉睡眠。
- **x64 版本在 ARM 電腦上不能用**：`1-install.cmd` 會自動選 ARM64 版本。如果你自己下載，請選 `windows-arm64`。
- **Port 8080 被占用**：把 `basalt_config.json` 裡的 `port` 改成別的。
- **不想在最後停下來等按鍵**：先設定環境變數 `BASALT_NO_PAUSE=1`。
