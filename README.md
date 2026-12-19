# nullclaw 發行版

nullclaw 是極輕量的 agent harness：Rust 常駐 daemon，搭配 TUI、CLI 與 Web。這個倉庫只放編譯好的發行檔、安裝腳本與授權；原始碼不在這裡。

> v0.1.1 是**試發行**（pre-release）。

## 支援平台

- Linux x86_64
- Linux aarch64（arm64）

需要 glibc 2.28 以上（目前的 Debian、Ubuntu LTS 都可以）。macOS、Windows 這一版不支援。

## 安裝

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/nullclaw-releases/main/install.sh | sh
```

- 不用 sudo，裝到 `~/.local/bin`（可用 `NULLCLAW_INSTALL_DIR` 換成別的絕對路徑）。
- `~/.local/bin` 不在 PATH 時，會在 shell 設定檔（bash 是 `~/.bashrc`、zsh 是 `~/.zshrc`、其他是 `~/.profile`）加一行帶 `# nullclaw-install` 標記的 PATH 設定，開新的終端機就能用。Debian、Ubuntu 預設的 `~/.profile` 登入時本來就會把 `~/.local/bin` 加進 PATH，這時不另外寫，重新登入就能用。
- 下載後先用 `SHA256SUMS` 核對，再試跑一次；核對不符、這台系統跑不起來、或 PATH 上已經有別處的 `nullclaw` 時都會中止，不動目前的安裝。
- 需要 `curl`、`tar`、`sha256sum`。

## 首次使用

```sh
nullclaw
```

第一次開會帶你選 provider、登入、選預設模型與推理強度。daemon 會自動啟動。

## 升級

重跑安裝那一行。daemon 在跑時會先停、換檔、再用原本的方式啟動；資料不動。

指定版本：

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/nullclaw-releases/main/install.sh | sh -s -- --version v0.1.1
```

## 移除

```sh
curl -fsSL https://raw.githubusercontent.com/kuanfu0430/nullclaw-releases/main/install.sh | sh -s -- --uninstall
```

會停 daemon、移除開機服務（有裝的話）、刪掉兩支執行檔與 PATH 設定。資料（`~/.local/share/nullclaw`）與設定（`~/.config/nullclaw`）會保留，要刪請自己刪。

用 `NULLCLAW_INSTALL_DIR` 裝在別處時，請用安裝結尾印出的移除指令（會帶上同一個目錄）；沒帶的話，會移除 PATH 上找到的那一份。

## 授權

MIT 或 Apache-2.0，二擇一（見 [LICENSE-MIT](LICENSE-MIT)、[LICENSE-APACHE](LICENSE-APACHE)）。
