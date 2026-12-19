#!/bin/sh
# nullclaw 安裝腳本（Linux x86_64、aarch64；REL-3）
#
#   安裝或升級：curl -fsSL https://raw.githubusercontent.com/kuanfu0430/nullclaw-releases/main/install.sh | sh
#   指定版本：  curl -fsSL …/install.sh | sh -s -- --version v0.1.1
#   移除：      curl -fsSL …/install.sh | sh -s -- --uninstall
#
# 環境變數：
#   NULLCLAW_INSTALL_DIR    安裝目錄（絕對路徑），預設 ~/.local/bin；移除時沒給就先看預設位置，再看 PATH 上的 nullclaw
#   NULLCLAW_DOWNLOAD_BASE  下載來源（測試與鏡像用）：讀 <base>/LATEST 與 <base>/<tag>/<檔名>
#
# 不用 sudo。資料（~/.local/share/nullclaw）與設定（~/.config/nullclaw）一律不動。

set -eu

REPO=kuanfu0430/nullclaw-releases
MARK='# nullclaw-install'
SCRIPT_URL=https://raw.githubusercontent.com/$REPO/main/install.sh

tmp=
dir=

say() {
	printf '%s\n' "$*"
}

die() {
	printf 'nullclaw 安裝：%s\n' "$*" >&2
	exit 1
}

# 結束時（含中止）刪掉暫存目錄，以及換檔中途留下的同目錄暫存檔。
cleanup() {
	if [ -n "$tmp" ]; then
		rm -rf "$tmp"
	fi
	if [ -n "$dir" ]; then
		rm -f "$dir/.nullclaw.new.$$" "$dir/.nullclawd.new.$$"
	fi
}

# systemd user 服務的 unit 檔（`nullclaw service install` 產生的位置）。
unit_file() {
	case ${XDG_CONFIG_HOME:-} in
	/*) printf '%s\n' "$XDG_CONFIG_HOME/systemd/user/nullclaw.service" ;;
	*) printf '%s\n' "$HOME/.config/systemd/user/nullclaw.service" ;;
	esac
}

# 裝成 systemd user 服務、而且正在執行。
service_active() {
	[ -f "$(unit_file)" ] &&
		command -v systemctl >/dev/null 2>&1 &&
		systemctl --user is-active --quiet nullclaw.service </dev/null >/dev/null 2>&1
}

# 單引號包起來，給印出的指令用。
quote() {
	printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

# 登入時 ~/.profile 自己就會把 ~/.local/bin 加進 PATH（Debian、Ubuntu 的預設 .profile）。這時再寫一行，登入後 PATH
# 會有兩個相同的項目（.profile 先載入 .bashrc、再自己加一次，M6-A-r1#2）。zsh 不讀 .profile；bash 有
# .bash_profile 或 .bash_login 時也不讀。
profile_adds() {
	[ "$dir" = "$HOME/.local/bin" ] && [ -f "$HOME/.profile" ] || return 1
	case ${SHELL:-} in
	*/zsh) return 1 ;;
	*/bash) [ ! -e "$HOME/.bash_profile" ] && [ ! -e "$HOME/.bash_login" ] || return 1 ;;
	esac
	grep -vF "$MARK" "$HOME/.profile" | grep -q '[.]local/bin'
}

# 這個安裝目錄的 nullclaw 看得到執行中的 daemon。
daemon_running() {
	[ -x "$dir/nullclaw" ] && "$dir/nullclaw" daemon status </dev/null >/dev/null 2>&1
}

install() {
	missing=
	for c in curl tar uname sha256sum; do
		command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
	done
	[ -z "$missing" ] || die "缺少必要的指令：$missing（請先安裝）"

	# 1. 平台
	os=$(uname -s)
	[ "$os" = Linux ] || die "目前只支援 Linux（這台是 $os）"
	arch=$(uname -m)
	case $arch in
	x86_64) target=x86_64-unknown-linux-gnu ;;
	aarch64 | arm64) target=aarch64-unknown-linux-gnu ;;
	*) die "目前只支援 x86_64 與 aarch64（arm64），這台是 $arch" ;;
	esac

	# 2. 版本與下載來源
	if [ -n "${NULLCLAW_DOWNLOAD_BASE:-}" ]; then
		base=${NULLCLAW_DOWNLOAD_BASE%/}
		latest_url=$base/LATEST
	else
		base=
		latest_url=https://raw.githubusercontent.com/$REPO/main/LATEST
	fi
	if [ -z "$want" ]; then
		want=$(curl -fsSL "$latest_url") || die "讀不到目前的版本（$latest_url）"
	fi
	tag=$(printf '%s' "$want" | tr -d '[:space:]')
	case $tag in
	[0-9]*) tag=v$tag ;;
	esac
	case $tag in
	v[0-9]*) ;;
	*) die "版本格式不對：$tag（例如 v0.1.1）" ;;
	esac
	case $tag in
	*[!0-9A-Za-z.+-]*) die "版本格式不對：$tag（例如 v0.1.1）" ;;
	esac
	if [ -n "$base" ]; then
		assets=$base/$tag
	else
		assets=https://github.com/$REPO/releases/download/$tag
	fi
	pkg=nullclaw-$tag-$target.tar.gz

	tmp=$(mktemp -d "${TMPDIR:-/tmp}/nullclaw-install.XXXXXX")
	say "下載 nullclaw $tag（$target）…"
	curl -fsSL -o "$tmp/$pkg" "$assets/$pkg" || die "下載失敗：$assets/$pkg"
	curl -fsSL -o "$tmp/SHA256SUMS" "$assets/SHA256SUMS" || die "下載失敗：$assets/SHA256SUMS"
	expected=$(awk -v f="$pkg" '$2 == f || $2 == "*" f { print $1; exit }' "$tmp/SHA256SUMS")
	[ -n "$expected" ] || die "SHA256SUMS 裡沒有 $pkg，已中止；目前的安裝沒有動"
	actual=$(sha256sum "$tmp/$pkg" | awk '{ print $1 }')
	[ "$expected" = "$actual" ] || die "檔案校驗不符（$pkg 的 SHA256 與 SHA256SUMS 不一致），已中止；目前的安裝沒有動"

	mkdir "$tmp/pkg"
	tar -xzf "$tmp/$pkg" -C "$tmp/pkg" || die "解壓縮失敗：$pkg"
	for b in nullclaw nullclawd; do
		[ -f "$tmp/pkg/$b" ] || die "壓縮檔裡缺少 $b，已中止"
	done

	# 3. 先在暫存目錄跑一次
	chmod 755 "$tmp/pkg/nullclaw" "$tmp/pkg/nullclawd"
	"$tmp/pkg/nullclawd" --version </dev/null >/dev/null 2>&1 ||
		die "這台系統不支援（需要 glibc 2.28 以上），已中止；目前的安裝沒有動"

	# 4. PATH 上別處的 nullclaw（避免同時存在兩份）
	here=$(cd "$dir" 2>/dev/null && pwd -P) || here=$dir
	nl='
'
	others=
	old_ifs=$IFS
	IFS=:
	set -f
	for p in $PATH; do
		[ -n "$p" ] || continue
		[ -f "$p/nullclaw" ] && [ -x "$p/nullclaw" ] || continue
		real=$(cd "$p" 2>/dev/null && pwd -P) || real=$p
		[ "$real" != "$here" ] || continue
		case "$nl$others" in
		*"$nl$p/nullclaw$nl"*) continue ;;
		esac
		others="$others$p/nullclaw$nl"
	done
	set +f
	IFS=$old_ifs
	if [ -n "$others" ]; then
		printf 'nullclaw 安裝：PATH 上還有別處的 nullclaw：\n%s' "$others" >&2
		die "請先移除它們（或從 PATH 拿掉），再重新安裝，避免同時存在兩份；目前的安裝沒有動"
	fi

	# 5. 安裝；原本的 daemon 在跑就是升級：停、換、用原本的方式啟動
	mkdir -p "$dir"
	restart=
	if [ -x "$dir/nullclaw" ]; then
		if service_active; then
			say "停止 daemon（systemd user 服務 nullclaw.service）…"
			systemctl --user stop nullclaw.service </dev/null || die "無法停止 nullclaw.service；沒有換檔"
			restart=service
		elif daemon_running; then
			say "停止執行中的 daemon…"
			"$dir/nullclaw" daemon stop </dev/null || die "無法停止 daemon；沒有換檔"
			restart=cli
		fi
	fi
	for b in nullclaw nullclawd; do
		cp "$tmp/pkg/$b" "$dir/.$b.new.$$" && chmod 755 "$dir/.$b.new.$$" && mv -f "$dir/.$b.new.$$" "$dir/$b" ||
			die "無法寫入 $dir/$b（原本在跑的 daemon 已停止）；處理後重跑安裝"
	done
	case $restart in
	service)
		systemctl --user start nullclaw.service </dev/null ||
			die "新版已裝好，但 nullclaw.service 沒有啟動；請執行 systemctl --user start nullclaw.service"
		say "daemon 已用新版重新啟動（systemd user 服務）"
		;;
	cli)
		"$dir/nullclaw" daemon start </dev/null ||
			die "新版已裝好，但 daemon 沒有啟動；請執行 nullclaw daemon start 查看原因"
		;;
	esac

	# 6. PATH：已在 PATH、或登入設定本來就會加入時不寫；寫的那一行自己也先看 PATH 裡有沒有，巢狀的 shell 不會重複加
	rc=
	relogin=
	case ":$PATH:" in
	*":$dir:"*) ;;
	*)
		case ${SHELL:-} in
		*/bash) rc=$HOME/.bashrc ;;
		*/zsh) rc=$HOME/.zshrc ;;
		*) rc=$HOME/.profile ;;
		esac
		if [ "$dir" = "$HOME/.local/bin" ]; then
			p='$HOME/.local/bin'
		else
			p=$dir
		fi
		line="case \":\$PATH:\" in *\":$p:\"*) ;; *) export PATH=\"$p:\$PATH\" ;; esac"
		if profile_adds; then
			relogin=1
			rc=
		elif ! { [ -f "$rc" ] && grep -qF "$MARK" "$rc"; }; then
			if [ -s "$rc" ] && [ -n "$(tail -c 1 "$rc")" ]; then
				printf '\n' >>"$rc"
			fi
			printf '%s %s\n' "$line" "$MARK" >>"$rc"
		fi
		;;
	esac

	# 7. 結果
	version=$("$dir/nullclaw" --version </dev/null 2>/dev/null) || version="nullclaw $tag"
	say ""
	say "已安裝 $version 到 $dir"
	if [ -n "$restart" ]; then
		say "這次是升級：daemon 已先停止、換檔後重新啟動；資料沒有動。"
	fi
	if [ -n "$rc" ]; then
		say "已在 $rc 加入 PATH 設定；開新的終端機就能用，或先在這個終端機執行："
		say "  export PATH=\"$dir:\$PATH\""
	elif [ -n "$relogin" ]; then
		say "重新登入後就能用（登入時 ~/.profile 會把 $dir 加進 PATH），或先在這個終端機執行："
		say "  export PATH=\"$dir:\$PATH\""
	fi
	say "下一步：執行 nullclaw，首次設定會帶你選 provider。"
	# 不是預設位置時，移除指令帶上同一個目錄（M6-A-r1#1）。
	if [ "$dir" = "$HOME/.local/bin" ]; then
		say "移除：curl -fsSL $SCRIPT_URL | sh -s -- --uninstall"
	else
		say "移除：curl -fsSL $SCRIPT_URL | NULLCLAW_INSTALL_DIR=$(quote "$dir") sh -s -- --uninstall"
	fi
}

uninstall() {
	# 沒指定目錄、預設位置也沒有時，照 PATH 找到的那一份（自訂目錄安裝、已照提示加入 PATH，M6-A-r1#1）：兩支執行檔
	# 都在同一個目錄才算。
	if [ -z "${NULLCLAW_INSTALL_DIR:-}" ] && [ ! -e "$dir/nullclaw" ]; then
		found=$(command -v nullclaw 2>/dev/null) || found=
		case $found in
		/*/nullclaw)
			if [ -e "${found%/nullclaw}/nullclawd" ]; then
				dir=${found%/nullclaw}
			fi
			;;
		esac
	fi
	if [ -e "$dir/nullclaw" ] && [ ! -w "$dir" ]; then
		die "$dir 裡有 nullclaw，但沒有權限移除（不是用這個腳本裝的？）；請自行移除"
	fi
	unit=$(unit_file)
	if [ -f "$unit" ]; then
		if service_active; then
			systemctl --user stop nullclaw.service </dev/null || die "無法停止 nullclaw.service；沒有移除"
		fi
		if [ -x "$dir/nullclaw" ]; then
			"$dir/nullclaw" service uninstall </dev/null || die "nullclaw service uninstall 失敗；沒有移除"
		fi
		if command -v systemctl >/dev/null 2>&1; then
			systemctl --user daemon-reload </dev/null >/dev/null 2>&1 || true
		fi
	fi
	if daemon_running; then
		"$dir/nullclaw" daemon stop </dev/null || die "無法停止 daemon；沒有移除"
	fi
	found=
	for b in nullclaw nullclawd; do
		if [ -e "$dir/$b" ]; then
			rm -f "$dir/$b"
			found=1
		fi
	done
	for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
		if [ -f "$rc" ] && grep -qF "$MARK" "$rc"; then
			grep -vF "$MARK" "$rc" >"$rc.nullclaw.$$" || true
			cat "$rc.nullclaw.$$" >"$rc"
			rm -f "$rc.nullclaw.$$"
			say "已從 $rc 移除 PATH 設定"
		fi
	done
	if [ -n "$found" ]; then
		say "已移除 $dir 裡的 nullclaw 與 nullclawd。"
	else
		say "$dir 裡沒有 nullclaw。"
	fi
	say "資料與設定都保留在 $HOME/.local/share/nullclaw 與 $HOME/.config/nullclaw；不需要的話請自行刪除。"
}

main() {
	action=install
	want=
	while [ $# -gt 0 ]; do
		case $1 in
		--uninstall) action=uninstall ;;
		--version)
			[ $# -ge 2 ] || die "--version 後面要接版本，例如 v0.1.1"
			want=$2
			shift
			;;
		*) die "不認得的參數：$1（可用：--version v<x.y.z>、--uninstall）" ;;
		esac
		shift
	done
	dir=${NULLCLAW_INSTALL_DIR:-$HOME/.local/bin}
	case $dir in
	/*) dir=${dir%/} ;;
	*) die "NULLCLAW_INSTALL_DIR 要是絕對路徑" ;;
	esac
	trap cleanup EXIT
	trap 'exit 1' HUP INT TERM
	if [ "$action" = uninstall ]; then
		uninstall
	else
		install
	fi
}

# 整個腳本讀完才執行（`curl … | sh` 時，子程序不會讀走還沒執行的腳本內容）。
main "$@"
