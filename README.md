# Mac Tool

常駐在 macOS 選單列的小工具。點一下圖示，就會跳出一個懸浮面板：上半部即時顯示這台 Mac 的 CPU、GPU、溫度、記憶體、硬碟、網路、電池與最耗資源的 App；下半部是四個常用工具——清潔螢幕、清潔鍵盤、轉換檔案、下載影片。

原生 SwiftUI 製作，安裝檔約 1.4 MB，支援 Apple Silicon 與 Intel，macOS 14 Sonoma 以上。介面依系統語言自動切換繁體中文或英文，外觀依系統切換淺色（Paper）與深色（Dusk），配色與版型取自 Terroir 設計系統。

<p>
  <img src="docs/panel-light.png" width="300" alt="選單列面板（淺色）">
  <img src="docs/panel-dark.png" width="300" alt="選單列面板（深色）">
</p>

## 功能

### 系統狀態

| 項目 | 顯示內容 |
| --- | --- |
| CPU | 使用率與近 60 秒走勢 |
| GPU | 使用率 |
| 溫度 | CPU 核心溫度（Apple Silicon） |
| 記憶體 | 已使用／總量（與「活動監視器」的「已使用記憶體」算法相同） |
| 硬碟 | 開機磁碟可用空間／總量、即時讀寫速度 |
| 網路 | 即時下載／上傳速度、走勢、本機 IP |
| 電池 | 電量、充電狀態、健康度、循環次數（筆電） |
| 最耗資源的 App | CPU 或記憶體用量前 5 名，可切換 |

面板打開時每 1.5 秒更新一次；關上後停止取樣，平常不耗電。

### 清潔螢幕

所有螢幕變成全黑，內建螢幕亮度調到最高，方便看清楚指紋與油污。按 `Esc`，或移動滑鼠後按「離開」即可結束，亮度會還原成原本的設定。

### 清潔鍵盤

選擇 30 秒、1 分鐘或 2 分鐘，鎖定期間所有按鍵（含修飾鍵、音量、亮度等媒體鍵）都沒有作用。時間到自動解鎖，也可以隨時用滑鼠或觸控板按「解鎖」提早結束。

<img src="docs/keyboard-light.png" width="520" alt="清潔鍵盤">

> 第一次使用需要到「系統設定 › 隱私權與安全性 › 輔助使用」打開 Mac Tool，App 內會引導你。

### 轉換檔案

把檔案拖進視窗（或按一下選擇），選擇目標格式後按「轉換」。全部在本機處理，不會上傳任何檔案。輸出預設存在原檔旁邊，也可以改成指定資料夾；遇到同名檔案會自動加上編號，不會覆蓋。

| 來源 | 可以轉成 |
| --- | --- |
| 圖片：PNG、JPG、HEIC、TIFF、GIF、BMP、WebP | PNG、JPG、HEIC、TIFF、PDF（多張可合併成一份 PDF） |
| PDF | PNG、JPG（每頁一張，144 dpi）、TXT |
| 文件：DOCX、DOC、RTF、TXT、HTML、ODT | PDF（A4）、TXT |
| 試算表：XLSX | CSV（每個工作表一個檔，UTF-8 含 BOM，Excel 開啟中文不會亂碼） |
| CSV | XLSX（以 0 開頭的數字如電話號碼會保留為文字） |

<img src="docs/converter-window.png" width="520" alt="轉換檔案">

### 下載影片

貼上影片網址，選擇「最佳畫質」、「1080p」、「720p」或「只要音訊 MP3」，按「下載」。預設存到「下載項目」資料夾。支援 YouTube、Instagram、Facebook、X（Twitter）、Vimeo、TikTok 等[上千個網站](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md)。

<img src="docs/downloader-window.png" width="520" alt="下載影片">

- 下載功能使用開源工具 [yt-dlp](https://github.com/yt-dlp/yt-dlp)，合併影音與轉 MP3 使用 [ffmpeg](https://ffmpeg.org)。它們**不包含在安裝檔裡**，第一次下載時 App 會自動從官方來源取得，放在 `~/Library/Application Support/Mac Tool/bin/`。如果你已經用 Homebrew 裝了 ffmpeg，會直接使用。
- 網站常常改版，遇到下載失敗時先按「更新」把 yt-dlp 更新到最新版。
- 影片預設以 H.264／AAC 的 MP4 下載，QuickTime 與「照片」都能直接播放。
- 私人或有限制的貼文（常見於 Instagram、Facebook），或出現「Sign in to confirm you're not a bot」時，在「使用瀏覽器登入狀態」選擇你已登入該網站的瀏覽器。選 Safari 需要先在「系統設定 › 隱私權與安全性 › 完整磁碟取用權限」打開 Mac Tool。

> 請只下載你擁有權利或已獲授權使用的內容，並遵守各網站的服務條款。

## 安裝

1. 到 [Releases](https://github.com/polarbear0827/Mac_Tool/releases/latest) 下載最新的 `MacTool-x.y.z.dmg`。
2. 打開 DMG，把 **Mac Tool** 拖進「應用程式」資料夾。
3. 打開「應用程式」裡的 Mac Tool。選單列右上方會出現一個儀表圖示。

### 第一次打開被擋下怎麼辦

這個 App 沒有使用 Apple 付費開發者憑證簽章與公證，所以第一次打開時 macOS 會顯示「無法打開」或「無法驗證開發者」。這是正常現象，處理方式：

1. 先試著打開一次，出現警告後按「完成」或「取消」。
2. 打開「系統設定 › 隱私權與安全性」，捲到最下面，在 Mac Tool 那一行按「強制打開」（或「仍要打開」），輸入密碼確認。

也可以在「終端機」執行下面這行，移除下載時加上的隔離標記：

```bash
xattr -dr com.apple.quarantine "/Applications/Mac Tool.app"
```

### 開機自動啟動

「系統設定 › 一般 › 登入項目與延伸功能」，在「登入時打開」按 `+` 加入 Mac Tool。

### 更新

下載新版 DMG，把新的 Mac Tool 拖進「應用程式」取代舊版。因為沒有開發者憑證，每個新版本的簽章都不同，更新後需要到「輔助使用」把 Mac Tool **移除再重新加入**，清潔鍵盤功能才會恢復。

### 解除安裝

結束 Mac Tool（面板右下角「結束」），把它從「應用程式」丟到垃圾桶，再刪除 `~/Library/Application Support/Mac Tool/`。

## 已知限制

- 亮度只能調整 Mac 內建螢幕；外接螢幕一樣會變全黑，但亮度不會改變。
- 溫度只支援 Apple Silicon；Intel Mac 會顯示「不支援」。
- Touch ID／電源鍵由系統直接處理，清潔鍵盤時無法停用，擦到時請小心。
- 文件轉 PDF 使用 macOS 內建的文字排版，複雜的 Word 版面（文字方塊、頁首頁尾、多欄）可能和 Word 顯示不同。
- XLSX 轉 CSV 輸出的是儲存格的值；日期會以 Excel 的序號數字呈現，公式則輸出最後計算的結果。
- Intel Mac 自動下載的 ffmpeg 是開發快照版（官方正式版只提供 Apple Silicon 版本）。

## 隱私

Mac Tool 不收集也不傳送任何資料。唯一的網路連線是：第一次使用下載功能時取得 yt-dlp（GitHub）與 ffmpeg（ffmpeg.martin-riedl.de），以及你自己貼上的影片網址。

## 從原始碼建置

需要 Xcode 15 以上（Swift 5.10）。

```bash
git clone https://github.com/polarbear0827/Mac_Tool.git
```

```bash
cd Mac_Tool && scripts/build.sh
```

會產生 `build/Mac Tool.app`（Apple Silicon + Intel 通用版）。要產生發佈用的 DMG 與 ZIP：

```bash
scripts/package.sh 1.0.0
```

開發時可以直接執行 `swift run`。幾個方便除錯的參數：

| 指令 | 用途 |
| --- | --- |
| `MacTool --render <資料夾>` | 把各畫面的淺色／深色版本輸出成 PNG，並印出感測器讀值 |
| `MacTool --convert <格式> <檔案…>` | 用與視窗相同的程式碼轉檔，例如 `--convert pdf a.docx` |
| `MacTool --download <網址> <資料夾>` | 用與視窗相同的程式碼下載影片 |
| `MACTOOL_LANG=en` | 強制使用英文介面 |

### 專案結構

```
Sources/MacTool/
├── main.swift                 App 進入點與各工具的串接
├── UI/                        Terroir 色彩與元件、選單列面板、視窗管理
├── Monitor/                   CPU、記憶體、硬碟、網路、GPU、電池、溫度讀取
├── Tools/                     清潔螢幕（亮度控制）、清潔鍵盤（事件攔截）
├── Converter/                 圖片、PDF、文件、XLSX/CSV 轉檔
└── Downloader/                yt-dlp / ffmpeg 管理與下載佇列
scripts/                       建置、打包、產生 App 圖示
```

---

## English

**Mac Tool** is a menu bar utility for macOS 14+. Click its icon for a floating panel with live CPU, GPU, temperature, memory, disk, network, battery and top-process stats, plus four tools:

- **Clean the screen** — every display turns black and the built-in display goes to full brightness. Press Esc to leave; brightness is restored.
- **Clean the keyboard** — blocks every key for 30 s, 1 min or 2 min. Unlock early with the mouse. Needs Accessibility permission.
- **Convert files** — images ↔ PNG/JPG/HEIC/TIFF/PDF, PDF → images/TXT, DOCX/RTF/TXT/HTML → PDF/TXT, XLSX → CSV, CSV → XLSX. Everything runs locally.
- **Download a video** — paste a YouTube, Instagram, Facebook, X or other link. Uses yt-dlp and ffmpeg, fetched automatically on first use.

Download the DMG from [Releases](https://github.com/polarbear0827/Mac_Tool/releases/latest) and drag the app to Applications. The app isn't notarized, so the first launch needs **System Settings › Privacy & Security › Open Anyway**. The interface follows the system language (Traditional Chinese or English) and appearance (light or dark).
