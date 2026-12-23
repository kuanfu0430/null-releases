#!/bin/sh
# null 安裝腳本（Linux x86_64、aarch64；REL-3）
#
#   安裝或升級：curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh
#   指定版本：  curl -fsSL …/install.sh | sh -s -- --version v0.2.0
#   移除：      curl -fsSL …/install.sh | sh -s -- --uninstall
#
# 環境變數：
#   NULL_INSTALL_DIR    安裝目錄（絕對路徑），預設 ~/.local/bin；移除時沒給就先看預設位置，再看 PATH 上的 null
#   NULL_DOWNLOAD_BASE  下載來源（測試與鏡像用）：讀 <base>/LATEST 與 <base>/<tag>/<檔名>
#
# 不用 sudo。升級時資料（~/.local/share/null）與設定（~/.config/null）不動；從改名前的舊版升級時，把舊名的設定、資料、
# 狀態目錄改名到新位置，中途失敗會改回去並重新啟動舊版（REN-3）。

set -eu

REPO=kuanfu0430/null-releases
MARK='# null-install'
# 改名前的產品名，只給搬移用；其他地方一律用 $OLD（cargo xtask check-rename 只放行這一行）。
OLD=nullclaw
SCRIPT_URL=https://raw.githubusercontent.com/$REPO/main/install.sh

nl='
'

tmp=
dir=
restart=    # 停機前 daemon 的啟動方式：service、cli；空的表示沒在跑，或已經啟動回來
was=        # 原本在跑的是哪一版；提交後要啟動的一律是 null
moves=      # 已改名的項目（一行舊路徑、一行新路徑，後做的在前面）
added=      # 這次新放進 $dir 的執行檔
unit_added= # 這次新裝了 null.service
committed=  # 新版已就位：之後失敗不再還原，往前走完
finished=   # 正常結束，或已經說明過失敗原因
removing=   # 正在解除安裝（中途結束時不還原，請用戶重跑）
left=       # 沒能清掉的舊版項目

say() {
	printf '%s\n' "$*"
}

die() {
	printf 'null 安裝：%s\n' "$*" >&2
	exit 1
}

# 結束時（含中止、訊號）：沒做完就收拾，再刪掉暫存目錄，以及換檔中途留下的同目錄暫存檔。
cleanup() {
	trap : HUP INT TERM # 收拾到一半不再被打斷
	[ -n "$finished" ] || settle
	if [ -n "$tmp" ]; then
		rm -rf "$tmp"
	fi
	if [ -n "$dir" ]; then
		rm -f "$dir/.null.new.$$" "$dir/.nulld.new.$$"
	fi
}

exists() {
	[ -e "$1" ] || [ -L "$1" ]
}

# <名稱>：systemd user 服務的 unit 檔（`<名稱> service install` 產生的位置）。
unit_file() {
	case ${XDG_CONFIG_HOME:-} in
	/*) printf '%s\n' "$XDG_CONFIG_HOME/systemd/user/$1.service" ;;
	*) printf '%s\n' "$HOME/.config/systemd/user/$1.service" ;;
	esac
}

# <名稱>：裝成 systemd user 服務、而且正在執行。
service_active() {
	[ -f "$(unit_file "$1")" ] &&
		command -v systemctl >/dev/null 2>&1 &&
		systemctl --user is-active --quiet "$1.service" </dev/null >/dev/null 2>&1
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

# <名稱>：這個安裝目錄的程式看得到執行中的 daemon。
daemon_running() {
	[ -x "$dir/$1" ] && "$dir/$1" daemon status </dev/null >/dev/null 2>&1
}

# 停機前記下的 daemon（$pid、$exe）還在不在。比對執行檔，避免 PID 被別的程序重用。
alive() {
	[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$(readlink "/proc/$pid/exe" 2>/dev/null)" = "$exe" ]
}

# <名稱>：停掉執行中的 daemon。停下來沒有，看程序是不是真的退出，不看停機指令的結束碼（daemon 收尾時，回應可能送不出來）。
# 從下指令前就記下啟動方式，之後不論怎麼中止，都會把它啟動回來。
stop_running() {
	[ -x "$dir/$1" ] || return 0
	if service_active "$1"; then
		mode=service
	elif daemon_running "$1"; then
		mode=cli
	else
		return 0
	fi
	pid=$("$dir/$1" daemon status </dev/null 2>/dev/null | awk '$1 == "pid" { print $2; exit }')
	exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || exe=
	was=$1
	restart=$mode
	stopped=1
	if [ "$mode" = service ]; then
		say "停止 daemon（systemd user 服務 $1.service）…"
		timeout 120 systemctl --user stop "$1.service" </dev/null >/dev/null 2>&1 || stopped=
	else
		say "停止執行中的 daemon…"
		timeout 120 "$dir/$1" daemon stop </dev/null >/dev/null 2>&1 || stopped=
	fi
	[ -n "$stopped$pid" ] || die "無法停止 daemon；目前的安裝沒有動"
	n=0
	while alive; do
		[ "$n" -lt 100 ] || die "daemon（pid $pid）沒有在時限內停止；目前的安裝沒有動"
		sleep 0.2
		n=$((n + 1))
	done
}

# 照停機前的方式啟動 $was；已經在跑就不必。
start_again() {
	[ -n "$restart" ] || return 0
	[ -z "$committed" ] || was=null
	started=1
	if ! daemon_running "$was"; then
		case $restart in
		service) systemctl --user start "$was.service" </dev/null || started= ;;
		cli) "$dir/$was" daemon start </dev/null || started= ;;
		esac
	fi
	restart=
	[ -n "$started" ]
}

# <設定檔> <sed 指令>：改寫 shell 設定檔（保留原檔的權限與連結）。
edit_rc() {
	if ! { sed "$2" "$1" >"$1.null.$$" && cat "$1.null.$$" >"$1"; } 2>/dev/null; then
		left="$left  $1 裡的 PATH 設定$nl"
	fi
	rm -f "$1.null.$$"
}

# 可能有舊版目錄的上層：設定、資料、狀態（log 可用 XDG_STATE_HOME 換位置）。只列還有舊名目錄的。
old_bases() {
	set -- "$HOME/.config" "$HOME/.local/share" "$HOME/.local/state"
	case ${XDG_STATE_HOME:-} in
	"$HOME/.local/state" | "$HOME/.local/state/") ;;
	/*) set -- "$@" "${XDG_STATE_HOME%/}" ;;
	esac
	for up; do
		if [ -d "$up/$OLD" ]; then
			printf '%s\n' "$up"
		fi
	done
}

# 有沒有要搬的舊版：舊程式還在，或只剩舊名的目錄、新版還沒裝過。
old_version() {
	[ -e "$dir/$OLD" ] || { [ ! -e "$dir/null" ] && [ -n "$(old_bases)" ]; }
}

# $dir 裡的 null 不是這個腳本裝的。安裝時先放 nulld、移除時最後刪 nulld，所以自己裝的一定有 nulld，裝到一半也是。
foreign() {
	for b in null nulld; do
		if exists "$dir/$b" && [ ! -f "$dir/$b" ]; then
			return 0
		fi
	done
	exists "$dir/null" && ! exists "$dir/nulld"
}

# 舊服務檔是不是 $dir 裡的舊版裝的：有標記，而且 ExecStart 指向它（含特殊字元時有引號與跳脫）。
unit_ours() {
	grep -qF "$OLD-managed" "$1" || return 1
	run=$(sed -n '/^ExecStart=/{
s/^ExecStart=//
/^"/{
s/^"\(.*\)"$/\1/
s/\\\(["\\]\)/\1/g
s/%%/%/g
}
p
q
}' "$1")
	[ "$run" = "$dir/${OLD}d" ] || [ "$run" -ef "$dir/${OLD}d" ]
}

# 搬移前的檢查，不通過就中止，舊版不動。
check_migration() {
	pairs=
	while IFS= read -r up; do
		if [ -n "$up" ] && exists "$up/null" && ! rmdir "$up/null" 2>/dev/null; then
			pairs="$pairs  舊：$up/$OLD$nl  新：$up/null$nl"
		fi
	done <<EOF
$(old_bases)
EOF
	# 同一個目錄裡有兩套資料庫（例如自己搬了目錄，又先用新版開過）。改名時主檔最後才改，所以只要 null.db 在，
	# 還留著的舊名檔就不是改到一半，而是另一套。
	for d in "$HOME/.local/share/$OLD" "$HOME/.local/share/null"; do
		for s in '' -wal -shm; do
			if exists "$d/$OLD.db$s" && { exists "$d/null.db" || exists "$d/null.db$s"; }; then
				pairs="$pairs  舊：$d/$OLD.db$nl  新：$d/null.db$nl"
				break
			fi
		done
	done
	if [ -n "$pairs" ]; then
		printf 'null 安裝：新位置已經有資料，沒有合併也沒有覆蓋：\n%s' "$pairs" >&2
		die "請決定要留哪一份，把另一份移走或改名後重新安裝；舊版沒有動"
	fi
	unit=$(unit_file "$OLD")
	if exists "$unit" && ! { [ -x "$dir/$OLD" ] && unit_ours "$unit"; }; then
		die "$unit 不是 $dir/$OLD 安裝的服務；請先自行停止並移除它（舊版在別的目錄時，用 NULL_INSTALL_DIR 指定那個目錄），再重新安裝；舊版沒有動"
	fi
	# 舊 daemon 在跑、但從這裡連不到（例如 XDG_RUNTIME_DIR 不同）：不能在它底下搬資料。
	lock=$HOME/.local/share/$OLD/${OLD}d.lock
	if [ -f "$lock" ] && command -v flock >/dev/null 2>&1 && ! flock -n "$lock" true &&
		! service_active "$OLD" && ! daemon_running "$OLD"; then
		die "舊版 daemon 還在執行，但從這個終端機連不到它；請在原本啟動它的環境停止後，再重新安裝；舊版沒有動"
	fi
}

# <舊路徑> <新路徑>：改名並記下來，還原時照相反的順序改回去。目的地已經有東西就不動。
move() {
	! exists "$2" || die "$2 已經存在，沒有覆蓋"
	moves="$1$nl$2$nl$moves"
	mv "$1" "$2" || die "無法把 $1 改名成 $2"
}

# <資料目錄>：資料庫連同 -wal、-shm 一起改名（舊版當掉時，最後幾筆還在 -wal 裡，REN-D2）。主檔最後才改。
rename_db() {
	for s in -wal -shm ''; do
		if exists "$1/$OLD.db$s"; then
			move "$1/$OLD.db$s" "$1/null.db$s"
		fi
	done
}

# 舊名的設定、資料、狀態目錄改名到新位置。資料庫先在舊目錄裡改好名，再搬目錄：新位置一出現就是完整的一套。
migrate_data() {
	rename_db "$HOME/.local/share/$OLD"
	while IFS= read -r up; do
		if [ -n "$up" ]; then
			move "$up/$OLD" "$up/null"
		fi
	done <<EOF
$(old_bases)
EOF
	rename_db "$HOME/.local/share/null" # 目錄先前就搬過來了、只差檔名
}

# 提交前中止：拿掉這次裝的服務檔與程式，把改過的名稱照相反的順序改回去。
undo() {
	if [ -n "$unit_added" ]; then
		"$dir/null" service uninstall </dev/null >/dev/null 2>&1 || true
		reload_units
	fi
	for b in $added; do
		rm -f "$dir/$b"
	done
	stuck=
	while IFS= read -r from && IFS= read -r to; do
		exists "$to" || continue # 記下來了，但還沒改成
		# 舊位置又被別的程式建出來時不覆蓋，列給用戶處理。
		if exists "$from" || ! mv "$to" "$from"; then
			stuck="$stuck  $to → $from$nl"
		fi
	done <<EOF
$moves
EOF
	[ -z "$stuck" ]
}

# 沒做完就結束：提交前還原，提交後往前走；原本在跑的 daemon 都要啟動回來。解除安裝不還原，照實說明做到哪裡。
settle() {
	if [ -n "$removing" ]; then
		if [ -z "$restart" ]; then
			state="daemon 已停止"
		elif start_again >&2; then
			state="daemon 還在執行"
			[ "$mode" != service ] || state="$state，但開機自動啟動可能已經取消"
		else
			state="daemon 沒有重新啟動"
		fi
		say "null 移除：沒有移除完（$state）；排除問題後重跑一次 --uninstall，就會繼續移除" >&2
		return 0
	fi
	[ -n "$committed$moves$added$restart" ] || return 0
	if [ -z "$committed" ] && ! undo; then
		printf 'null 安裝：以下項目沒能改回原本的名稱，請自行改回後再啟動：\n%s' "$stuck" >&2
		return 0
	fi
	if ! start_again >&2; then
		say "null 安裝：原本在跑的 daemon 沒有啟動；請自行啟動" >&2
	fi
	if [ -n "$committed" ]; then
		say "null 安裝：新版已裝好，但後續步驟沒有做完；重跑一次安裝就會補完" >&2
	else
		say "null 安裝：已還原，原本的安裝照常可用" >&2
	fi
}

reload_units() {
	if command -v systemctl >/dev/null 2>&1; then
		systemctl --user daemon-reload </dev/null >/dev/null 2>&1 || true
	fi
}

# <路徑…>：刪掉舊版的檔案，刪不掉的記下來。
drop() {
	for f; do
		rm -f "$f" 2>/dev/null || left="$left  $f$nl"
	done
}

# 新版已就位：清掉舊服務檔、執行期檔案、PATH 標記，最後才刪舊程式（重跑時靠它認出還沒清完）。失敗就記下來，繼續往前。
remove_old() {
	unit=$(unit_file "$OLD")
	if exists "$unit"; then
		"$dir/$OLD" service uninstall </dev/null >/dev/null 2>&1 || left="$left  $unit$nl"
		reload_units
	fi
	# 舊 daemon 停止後還留著 socket 鎖；沒有 XDG_RUNTIME_DIR 時 socket 在狀態目錄，已跟著改名。
	run=${XDG_RUNTIME_DIR:-$HOME/.local/state}/$OLD
	drop "$HOME/.local/share/null/${OLD}d.lock" "$run/${OLD}d.sock" "$run/${OLD}d.sock.lock" "$run/client-start.lock" \
		"$HOME/.local/state/null/${OLD}d.sock" "$HOME/.local/state/null/${OLD}d.sock.lock"
	rmdir "$run" 2>/dev/null || true
	for f in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
		if [ -f "$f" ] && grep -qF "# $OLD-install" "$f"; then
			if grep -qF "$MARK" "$f"; then
				edit_rc "$f" "/# $OLD-install/d"
			else
				edit_rc "$f" "s/# $OLD-install/$MARK/"
			fi
		fi
	done
	drop "$dir/${OLD}d" "$dir/$OLD"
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
	if [ -n "${NULL_DOWNLOAD_BASE:-}" ]; then
		base=${NULL_DOWNLOAD_BASE%/}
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
	*) die "版本格式不對：$tag（例如 v0.2.0）" ;;
	esac
	case $tag in
	*[!0-9A-Za-z.+-]*) die "版本格式不對：$tag（例如 v0.2.0）" ;;
	esac
	if [ -n "$base" ]; then
		assets=$base/$tag
	else
		assets=https://github.com/$REPO/releases/download/$tag
	fi
	pkg=null-$tag-$target.tar.gz

	tmp=$(mktemp -d "${TMPDIR:-/tmp}/null-install.XXXXXX")
	say "下載 null $tag（$target）…"
	curl -fsSL -o "$tmp/$pkg" "$assets/$pkg" || die "下載失敗：$assets/$pkg"
	curl -fsSL -o "$tmp/SHA256SUMS" "$assets/SHA256SUMS" || die "下載失敗：$assets/SHA256SUMS"
	expected=$(awk -v f="$pkg" '$2 == f || $2 == "*" f { print $1; exit }' "$tmp/SHA256SUMS")
	[ -n "$expected" ] || die "SHA256SUMS 裡沒有 $pkg，已中止；目前的安裝沒有動"
	actual=$(sha256sum "$tmp/$pkg" | awk '{ print $1 }')
	[ "$expected" = "$actual" ] || die "檔案校驗不符（$pkg 的 SHA256 與 SHA256SUMS 不一致），已中止；目前的安裝沒有動"

	mkdir "$tmp/pkg"
	tar -xzf "$tmp/$pkg" -C "$tmp/pkg" || die "解壓縮失敗：$pkg"
	for b in null nulld; do
		[ -f "$tmp/pkg/$b" ] || die "壓縮檔裡缺少 $b，已中止"
	done

	# 3. 先在暫存目錄跑一次
	chmod 755 "$tmp/pkg/null" "$tmp/pkg/nulld"
	"$tmp/pkg/nulld" --version </dev/null >/dev/null 2>&1 ||
		die "這台系統不支援（需要 glibc 2.28 以上），已中止；目前的安裝沒有動"

	# 4. PATH 上別處的 null 或舊版（避免同時存在兩份）
	here=$(cd "$dir" 2>/dev/null && pwd -P) || here=$dir
	others=
	old_ifs=$IFS
	IFS=:
	set -f
	for p in $PATH; do
		[ -n "$p" ] || continue
		real=$(cd "$p" 2>/dev/null && pwd -P) || continue
		[ "$real" != "$here" ] || continue
		for f in "$p/null" "$p/$OLD"; do
			[ -f "$f" ] && [ -x "$f" ] || continue
			case "$nl$others" in
			*"$nl$f$nl"*) ;;
			*) others="$others$f$nl" ;;
			esac
		done
	done
	set +f
	IFS=$old_ifs
	if [ -n "$others" ]; then
		printf 'null 安裝：PATH 上還有別處的 null 或舊版：\n%s' "$others" >&2
		die "請先移除它們（或從 PATH 拿掉），再重新安裝，避免同時存在兩份；要直接升級其中一份，用 NULL_INSTALL_DIR 指定它的目錄。目前的安裝沒有動"
	fi

	if foreign; then
		die "$dir 裡已經有 null，但不是這個腳本裝的：$dir/null；請先移走或改名，或用 NULL_INSTALL_DIR 換一個安裝目錄。目前的安裝沒有動"
	fi

	# 5. 安裝；原本的 daemon 在跑就是升級：停、換、用原本的方式啟動。有改名前的舊版時，換檔前先把資料搬到新名稱
	moved=
	if old_version; then
		check_migration
		stop_running "$OLD"
		migrate_data
		moved=1
	fi
	mkdir -p "$dir"
	stop_running null
	upgraded=$restart
	if ! exists "$dir/null"; then
		added="nulld null"
	fi
	for b in nulld null; do
		cp "$tmp/pkg/$b" "$dir/.$b.new.$$" && chmod 755 "$dir/.$b.new.$$" && mv -f "$dir/.$b.new.$$" "$dir/$b" ||
			die "無法寫入 $dir/$b；處理後重跑安裝"
	done
	# 舊版裝成服務的：先裝好新服務檔才算提交，之後才移除舊的，任何時候都至少有一份有效的服務檔
	if [ -n "$moved" ] && exists "$(unit_file "$OLD")"; then
		exists "$(unit_file null)" || unit_added=1
		"$dir/null" service install </dev/null >/dev/null || die "無法把新版裝成服務"
		reload_units
	fi
	committed=1
	if [ -n "$moved" ]; then
		remove_old
	fi
	if ! start_again; then
		finished=1
		case $upgraded in
		service) die "新版已裝好，但 null.service 沒有啟動；請執行 systemctl --user start null.service" ;;
		*) die "新版已裝好，但 daemon 沒有啟動；請執行 null daemon start 查看原因" ;;
		esac
	fi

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
	version=$("$dir/null" --version </dev/null 2>/dev/null) || version="null $tag"
	say ""
	say "已安裝 $version 到 $dir"
	if [ -n "$moved" ]; then
		if [ -n "$left" ]; then
			old="舊版還有項目沒能清掉，列在下面"
		else
			old="舊版已移除"
		fi
		say "已從舊版（$OLD）搬移：設定、資料、服務商登入都保留，$old。以後執行 null。"
		say "各專案資料夾裡的 .$OLD/ 沒有動；有用到的話，請自行改名成 .null/。"
	elif [ -n "$upgraded" ]; then
		say "這次是升級：daemon 已先停止、換檔後重新啟動；資料沒有動。"
	fi
	if [ -n "$rc" ]; then
		say "已在 $rc 加入 PATH 設定；開新的終端機就能用，或先在這個終端機執行："
		say "  export PATH=\"$dir:\$PATH\""
	elif [ -n "$relogin" ]; then
		say "重新登入後就能用（登入時 ~/.profile 會把 $dir 加進 PATH），或先在這個終端機執行："
		say "  export PATH=\"$dir:\$PATH\""
	fi
	if [ -n "$left" ]; then
		printf '以下舊版項目沒能清掉，請自行移除：\n%s' "$left" >&2
	fi
	say "下一步：執行 null，首次設定會帶你選 provider。"
	# 不是預設位置時，移除指令帶上同一個目錄（M6-A-r1#1）。
	if [ "$dir" = "$HOME/.local/bin" ]; then
		say "移除：curl -fsSL $SCRIPT_URL | sh -s -- --uninstall"
	else
		say "移除：curl -fsSL $SCRIPT_URL | NULL_INSTALL_DIR=$(quote "$dir") sh -s -- --uninstall"
	fi
}

uninstall() {
	# 沒指定目錄、預設位置也沒有時，照 PATH 找到的那一份（自訂目錄安裝、已照提示加入 PATH，M6-A-r1#1）：兩支執行檔
	# 都在同一個目錄才算。
	if [ -z "${NULL_INSTALL_DIR:-}" ] && [ ! -e "$dir/null" ]; then
		found=$(command -v null 2>/dev/null) || found=
		case $found in
		/*/null)
			if [ -e "${found%/null}/nulld" ]; then
				dir=${found%/null}
			fi
			;;
		esac
	fi
	if [ -e "$dir/null" ] && [ ! -w "$dir" ]; then
		die "$dir 裡有 null，但沒有權限移除（不是用這個腳本裝的？）；請自行移除"
	fi
	found=
	if foreign; then
		say "$dir/null 不是這個腳本裝的，沒有動。"
	else
		removing=1
		stop_running null
		if [ -f "$(unit_file null)" ] && [ -x "$dir/null" ]; then
			"$dir/null" service uninstall </dev/null || die "無法移除服務檔 $(unit_file null)"
			reload_units
		fi
		restart=
		for b in null nulld; do
			if exists "$dir/$b"; then
				rm -f "$dir/$b"
				found=1
			fi
		done
	fi
	for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
		if [ -f "$rc" ] && grep -qF "$MARK" "$rc"; then
			edit_rc "$rc" "/$MARK/d"
			say "已從 $rc 移除 PATH 設定"
		fi
	done
	if [ -n "$left" ]; then
		printf '以下項目沒能改寫，請自行處理：\n%s' "$left" >&2
	fi
	if [ -n "$found" ]; then
		say "已移除 $dir 裡的 null 與 nulld。"
	elif ! foreign; then
		say "$dir 裡沒有 null。"
	fi
	say "資料與設定都保留在 $HOME/.local/share/null 與 $HOME/.config/null；不需要的話請自行刪除。"
}

main() {
	action=install
	want=
	while [ $# -gt 0 ]; do
		case $1 in
		--uninstall) action=uninstall ;;
		--version)
			[ $# -ge 2 ] || die "--version 後面要接版本，例如 v0.2.0"
			want=$2
			shift
			;;
		*) die "不認得的參數：$1（可用：--version v<x.y.z>、--uninstall）" ;;
		esac
		shift
	done
	dir=${NULL_INSTALL_DIR:-$HOME/.local/bin}
	case $dir in
	/*) dir=${dir%/} ;;
	*) die "NULL_INSTALL_DIR 要是絕對路徑" ;;
	esac
	trap cleanup EXIT
	trap 'exit 1' HUP INT TERM
	if [ "$action" = uninstall ]; then
		uninstall
	else
		install
	fi
	finished=1
}

# 整個腳本讀完才執行（`curl … | sh` 時，子程序不會讀走還沒執行的腳本內容）。
main "$@"
