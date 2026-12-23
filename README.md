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
- `~/.local/bin` 不在 PATH 時，會在 shell 設定檔（bash 是 `~/.bashrc`、zsh 是 `~/.zshrc`、其他是 `~/.profile`）加一行帶 `# null-install` 標記的 PATH 設定，開新的終端機就能用。Debian、Ubuntu 預設的 `~/.profile` 登入時本來就會把 `~/.local/bin` 加進 PATH，這時不另外寫，重新登入就能用。
- 下載後先用 `SHA256SUMS` 核對，再試跑一次；核對不符、這台系統跑不起來、PATH 上已經有別處的 `null` 或 0.1.x、或安裝目錄裡有你自己的同名 `null` 時都會中止，不動目前的安裝。
- 需要 `curl`、`tar`、`sha256sum`。

## 首次使用

```sh
null
```

第一次開會帶你選 provider、登入、選預設模型與推理強度。daemon 會自動啟動。

## 升級

重跑安裝那一行。daemon 在跑時會先停、換檔、再用原本的方式啟動；資料不動。

指定版本：

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh -s -- --version v0.2.0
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

會停 daemon、移除開機服務（有裝的話）、刪掉兩支執行檔與 PATH 設定。資料（`~/.local/share/null`）與設定（`~/.config/null`）會保留，要刪請自己刪。

用 `NULL_INSTALL_DIR` 裝在別處時，請用安裝結尾印出的移除指令（會帶上同一個目錄）；沒帶的話，會移除 PATH 上找到的那一份。

## 授權

MIT 或 Apache-2.0，二擇一（見 [LICENSE-MIT](LICENSE-MIT)、[LICENSE-APACHE](LICENSE-APACHE)）。
