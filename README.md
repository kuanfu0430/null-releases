# null 發行版

null 是極輕量的 agent harness：Rust 常駐 daemon，搭配 TUI、CLI 與 Web。這個倉庫只放編譯好的發行檔、安裝腳本與授權；原始碼不在這裡。

## 支援平台

- Linux x86_64
- Linux aarch64（arm64）

需要 glibc 2.28 以上（目前的 Debian、Ubuntu LTS 都可以）。macOS、Windows 這一版不支援。

## 安裝

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh
```

- 不用 sudo，裝到 `~/.local/bin`（可用 `NULL_INSTALL_DIR` 換成別的絕對路徑）。
- 之後新開的 zsh 與 bash 都能直接執行 `null`：安裝程式會在設定檔加一行帶 `# null-install` 標記的 PATH 設定，zsh 寫 `~/.zshenv`（還沒裝 zsh 也會寫），bash 寫 `~/.bashrc`，登入 shell 是其他種類時另外寫 `~/.profile`。Debian、Ubuntu 預設的 `~/.profile` 登入時本來就會把 `~/.local/bin` 加進 PATH，這時 bash 不另外寫，重新登入就能用。
- 裝好後新開的終端機找不到 `null` 時，重跑一次安裝就會補上，不會重複加。
- 下載後先用 `SHA256SUMS` 核對，再試跑一次；核對不符、這台系統跑不起來、PATH 上已經有別處的 `null` 或 0.1.x、或安裝目錄裡有你自己的同名 `null` 時都會中止，不動目前的安裝。
- 需要 `curl`、`tar`、`sha256sum`。

## 首次使用

```sh
null
```

第一次開會帶你選 provider、登入、選預設模型與推理強度。內建 Anthropic、OpenAI、ChatGPT 訂閱、Google Gemini；其他服務商或本機模型選「新增自訂服務商」，填網址與 API key。Gemini 還沒有用真實服務測試過。daemon 會自動啟動。

## 復古字型（可選）

`Null Retro` 是倚天風格的 16 點陣字型，v0.5.0 起提供。不裝也能正常使用。

字型要裝在顯示畫面的那一台，不是跑 null 的那一台。直接在 Linux 桌面上用時，安裝或升級 null 會自動裝好（已經有就不動）。從 Mac 或別台 Linux 用 ssh 連進來時，在那一台執行這一行，只裝字型：

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh -s -- --font
```

其他裝置，或想自己裝：[下載字型檔](https://github.com/kuanfu0430/null-releases/releases/latest/download/NullRetro-Regular.ttf)。

裝好後要自己在終端機的設定選字型，畫面才會換：

- macOS「終端機」、iTerm2：在描述檔的文字設定選 Null Retro、字級 16，關掉反鋸齒與「東亞混淆字元較寬」（iTerm2 是 Ambiguous characters are double-width）。
- Linux 桌面：在終端機的設定選 Null Retro、字級 12（96 DPI 時是 16 像素）。
- 手機的 SSH App 能不能裝看 App。Linux 純文字主控台（tty）不能用，要改用 kmscon。
- 實際測過的是 Linux 的 xfce4-terminal 與 xterm。macOS 只測過安裝字型檔，終端機的設定與畫面沒有實測；其他沒有實測。
- 漢字字形出自標示為公有領域的 taipei16，英數出自 UNI-VGA（著作權與授權聲明在字型檔的授權欄），其餘為 null 製作。

## 升級

重跑安裝那一行。daemon 在跑時會先停、換檔、再用原本的方式啟動；資料不動。從 `ssh` 或排程這類環境升級也可以；真的連不到執行中的 daemon 時，會在換檔前中止並說明。

指定版本：

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh -s -- --version v0.2.1
```

### 從 0.1.x 升級

0.2.0 起產品改名為 null。重跑安裝那一行，就會把舊名的設定、資料、登入搬到新位置，並移除舊程式與舊服務；以後執行 `null`。

- 新位置已經有資料時會中止，並列出兩邊的位置，請你決定留哪一份。
- 搬移途中失敗會改回去，重新啟動舊版。
- 各專案裡舊名的專案層目錄不會自動搬，有用到請自行改名成 `.null/`。
- 瀏覽器要重新登入一次（`null web login`）。

## 移除

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh -s -- --uninstall
```

會停 daemon、移除開機服務（有裝的話）、刪掉兩支執行檔、設定檔裡的那一行 PATH 設定與安裝時放的終端機字型。資料（`~/.local/share/null`）與設定（`~/.config/null`）會保留，要刪請自己刪。

用 `NULL_INSTALL_DIR` 裝在別處時，請用安裝結尾印出的移除指令（會帶上同一個目錄）；沒帶的話，會移除 PATH 上找到的那一份。

## 授權

MIT 或 Apache-2.0，二擇一（見 [LICENSE-MIT](LICENSE-MIT)、[LICENSE-APACHE](LICENSE-APACHE)）。
