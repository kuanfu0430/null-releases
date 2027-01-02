# null 發行版

null 是極輕量的 agent harness：Rust 常駐 daemon，搭配 TUI、CLI 與 Web。這個倉庫只放編譯好的發行檔、安裝腳本與授權。

支援 Linux x86_64、aarch64，需要 glibc 2.28 以上、`curl`、`tar`、`sha256sum`。macOS、Windows 不支援。

## 安裝與升級

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh
```

- 不用 sudo，裝到 `~/.local/bin`（可用 `NULL_INSTALL_DIR` 換），並在 shell 設定檔加一行 `# null-install` 的 PATH。新開的終端機找不到 `null` 時重跑一次。
- 下載後會核對並試跑；有問題，或別處已經有 `null` 時會中止，不動目前的安裝。
- 升級：`null update`（0.6.0 起；`--check` 只看有沒有新版），或重跑同一行。資料不動。指定版本加 `-s -- --version v0.8.0`。
- 0.1.x 升級時會把舊名的設定、資料、登入搬過來；新位置已經有資料時會中止，請你決定留哪一份。瀏覽器要重新登入。

裝好後執行 `null`，第一次會帶你登入、選服務商與模型。內建 Anthropic、OpenAI、ChatGPT 訂閱、Google Gemini、DeepSeek、OpenRouter、OpenCode Go、Command Code，也可以新增自訂服務商（OpenAI Chat Completions、OpenAI Responses、Anthropic、Gemini 格式）。有多種 API 格式的服務商，在 `/provider` 選。Gemini、DeepSeek、OpenRouter、OpenCode Go、Command Code 還沒有用真實服務測試過。

MCP 伺服器（Streamable HTTP）在 `/mcp` 或 `/settings` 新增、修改，填網址與 API key 就能用；寫在 `config.toml` 的在畫面上只能看、開關與登入。

**身份**：在 `/agents` 把工作說明、模型、推理強度、能用的工具存成一份，用 `/profile` 選給主代理，也成為下次新對話的預設；子代理也能用。主代理派出的子代理做完後，可以請同一個接著做。不需要時在 `/settings` 關掉「身份與派工工具」，馬上生效。

TUI 用 `Enter` 送出；Web 用 `Ctrl+Enter`（Mac 也可以用 `⌘+Enter`）送出，`Enter` 是換行，手機按「送出」。

## 貼上

- `Ctrl+V` 就是貼上，右鍵也可以。終端機自己的貼上（`Ctrl+Shift+V`、Mac 的 `Cmd+V`）一直有效。
- 在本機桌面用：裝 `xclip`（Wayland 用 `wl-clipboard`），例如 `sudo apt install xclip`，再重開 null。之後 `Ctrl+V`、右鍵直接貼上，反白也能複製。
- 用 SSH 連進來，或沒有裝上面的工具時，GNOME 終端機、Ptyxis、xfce4-terminal 不讓程式讀剪貼簿。這時 null 把滑鼠還給終端機：右鍵、拖曳選取都和在 null 外面一樣，滾輪照樣捲動，但不能點選畫面上的項目。想直接用 `Ctrl+V`，在**開終端機的那一台**執行一次：

  ```sh
  # Ptyxis（新版 Ubuntu 的預設終端機）
  gsettings set org.gnome.Ptyxis.Shortcuts paste-clipboard '<ctrl>v'
  # GNOME 終端機
  gsettings set org.gnome.Terminal.Legacy.Keybindings:/org/gnome/terminal/legacy/keybindings/ paste '<Control>v'
  ```

  還原：把同一行的 `set` 換成 `reset`，並拿掉最後的值。改了之後，這個終端機裡的其他程式也收不到 `Ctrl+V`，例如 vim 的區塊選取要改按 `Ctrl+Q`。
- 滑鼠要固定由 null 或終端機處理，用 `/settings` 的 `tui.mouse`（`auto`、`on`、`off`）。

## 復古字型（可選）

`Null Retro` 是倚天風格的 16 點陣字型，**要裝在顯示畫面的那一台**。Linux 桌面安裝或升級 null 時會自動裝好；從 Mac 或別台 Linux 用 ssh 連進來時，在那一台執行：

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh -s -- --font
```

也可以[下載字型檔](https://github.com/kuanfu0430/null-releases/releases/latest/download/NullRetro-Regular.ttf)自己裝。裝好後在終端機的設定選字型：

- macOS「終端機」、iTerm2：字級 16，關掉反鋸齒與「東亞混淆字元較寬」。
- Linux 桌面：字級 12（96 DPI）。純文字主控台（tty）不能用。
- 只在 xfce4-terminal 與 xterm 看過畫面，其他沒有實測。

漢字字形出自標示為公有領域的 taipei16，英數出自 UNI-VGA（著作權與授權聲明在字型檔的授權欄），其餘為 null 製作。

## 移除

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh -s -- --uninstall
```

資料（`~/.local/share/null`）與設定（`~/.config/null`）會保留。裝在別處時，用安裝結尾印出的移除指令。

## 授權

MIT 或 Apache-2.0，二擇一（見 [LICENSE-MIT](LICENSE-MIT)、[LICENSE-APACHE](LICENSE-APACHE)）。
