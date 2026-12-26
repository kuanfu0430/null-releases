#!/bin/sh
# null 安裝腳本（Linux x86_64、aarch64；REL-3）
#
#   安裝或升級：curl -fsSL https://raw.githubusercontent.com/kuanfu0430/null-releases/main/install.sh | sh
#   指定版本：  curl -fsSL …/install.sh | sh -s -- --version v0.2.0
#   移除：      curl -fsSL …/install.sh | sh -s -- --uninstall
#   只裝字型：  curl -fsSL …/install.sh | sh -s -- --font（顯示畫面的那一台用，macOS 也可以）
#               --font 可以加 --version；--uninstall 要單獨用
#
# 環境變數：
#   NULL_INSTALL_DIR    安裝目錄（絕對路徑），預設 ~/.local/bin；移除時沒給就先看預設位置，再看 PATH 上的 null
#   NULL_DOWNLOAD_BASE  下載來源（測試與鏡像用）：讀 <base>/LATEST 與 <base>/<tag>/<檔名>
#
# 這個檔會在 macOS 的 /bin/sh（bash 3.2）執行：變數後面緊接中文時要寫 ${名稱}，不然中文的位元組會被當成變數名稱。
#
# 不用 sudo。升級時資料（~/.local/share/null）與設定（~/.config/null）不動；從改名前的舊版升級時，把舊名的設定、資料、
# 狀態目錄改名到新位置，中途失敗會改回去並重新啟動舊版（REN-3）。

set -eu

REPO=kuanfu0430/null-releases
MARK='# null-install'
# 可能有標記行的設定檔（在 $HOME 底下）。.zshrc 是 0.2.0 最初的安裝腳本與改名前的舊版寫的，現在 zsh 寫 .zshenv。
RC_FILES='.zshenv .zshrc .bashrc .profile'
# 改名前的產品名，只給搬移用；其他地方一律用 $OLD（cargo xtask check-rename 只放行這一行）。
OLD=nullclaw
SCRIPT_URL=https://raw.githubusercontent.com/$REPO/main/install.sh
FONT=NullRetro-Regular.ttf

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
via=        # 用哪一種環境找到 daemon 的（見 with）；空的是目前的環境
writing=    # 正在寫的同目錄暫存檔；換好或刪掉就清空

say() {
	printf '%s\n' "$*"
}

die() {
	printf 'null 安裝：%s\n' "$*" >&2
	exit 1
}

# 結束時（含中止、訊號）：沒做完就收拾，再刪掉暫存檔與暫存目錄。結束碼是主流程的，收拾時的失敗只說明，不能改掉它。
cleanup() {
	code=$?
	set +e
	trap : HUP INT TERM # 收拾到一半不再被打斷
	[ -n "$finished" ] || settle
	discard
	if [ -n "$tmp" ]; then
		rm -rf "$tmp" 2>/dev/null || say "null 安裝：暫存目錄沒能刪除：$tmp" >&2
	fi
	exit "$code"
}

# 刪掉換檔中途留下的暫存檔 $writing；還沒建立的（例如目錄進不去）不算。
discard() {
	if [ -n "$writing" ] && exists "$writing"; then
		rm -f "$writing" 2>/dev/null || say "null 安裝：暫存檔沒能刪除：$writing" >&2
	fi
	writing=
}

# <來源> <目的地> <權限>：同目錄先寫暫存檔再改名，讀的人不會看到寫一半的檔。
replace() {
	writing=${2%/*}/.${2##*/}.new.$$
	if cp "$1" "$writing" && chmod "$3" "$writing" && mv -f "$writing" "$2"; then
		writing=
	else
		discard
		return 1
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

# <指令…>：用 $via 的環境執行。socket 與 systemd user 的位置都看 XDG_RUNTIME_DIR，而這個腳本可能從沒有它的環境執行（cron、
# `ssh 主機 '…'`），daemon 當初也可能是從那種環境啟動的（ARC-D31）。
with() {
	case $via in
	run) env XDG_RUNTIME_DIR="/run/user/$(id -u)" "$@" ;;
	none) env -u XDG_RUNTIME_DIR "$@" ;;
	*) "$@" ;;
	esac
}

# <名稱>：這個 HOME 的資料庫鎖（ARC-1）。
lock_file() {
	printf '%s\n' "$HOME/.local/share/$1/${1}d.lock"
}

# <名稱>：這個 HOME 的 daemon 裝成 systemd user 服務、而且正在執行。systemd 只有一份，同名的服務可能是別的 HOME 的（這裡也有
# unit 檔，但 systemd 讀的不是這一份），所以要看它的主程序是不是開著這個 HOME 的鎖檔。是的話記下 $pid。
service_active() {
	[ -f "$(unit_file "$1")" ] &&
		command -v systemctl >/dev/null 2>&1 &&
		with systemctl --user is-active --quiet "$1.service" </dev/null >/dev/null 2>&1 || return 1
	pid=$(with systemctl --user show -p MainPID "$1.service" </dev/null 2>/dev/null | sed -n 's/^MainPID=//p')
	if [ -z "$pid" ]; then # 問不到主程序，改看連到的是不是自己的
		daemon_running "$1"
		return
	fi
	lock=$(lock_file "$1")
	for fd in "/proc/$pid/fd"/*; do
		[ ! "$fd" -ef "$lock" ] || return 0
	done
	return 1
}

# 單引號包起來，給印出的指令用。
quote() {
	printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

# 登入時 ~/.profile 自己就會把 ~/.local/bin 加進 PATH（Debian、Ubuntu 的預設 .profile）；註解與標記行不算。
profile_adds() {
	[ "$dir" = "$HOME/.local/bin" ] && [ -f "$HOME/.profile" ] &&
		sed "/^[[:space:]]*#/d; /$MARK/d" "$HOME/.profile" 2>/dev/null | grep -q '[.]local/bin'
}

# <設定檔>：還沒有標記行就加上 $line。寫不進去時不中止，記下來最後說明。
add_path() {
	if [ -f "$1" ] && grep -qF "$MARK" "$1" 2>/dev/null; then
		return 0
	fi
	gap=
	if [ -s "$1" ] && [ -n "$(tail -c 1 "$1" 2>/dev/null)" ]; then
		gap=$nl
	fi
	if { printf '%s%s\n' "$gap" "$line" >>"$1"; } 2>/dev/null; then
		wrote="$wrote  $1$nl"
	else
		unwritten="$unwritten  $1$nl"
	fi
}

# <名稱>：這個安裝目錄的程式連得到這個 HOME 的 daemon。socket 的位置可能和別的 HOME 共用（相同的 XDG_RUNTIME_DIR、/run/user
# 底下），連到的不一定是自己的，所以一律核對它用的資料庫；不是自己的不能去停它（REL-D7）。是的話記下 $pid。
daemon_running() {
	[ -x "$dir/$1" ] || return 1
	seen=$(with "$dir/$1" daemon status </dev/null 2>/dev/null) || return 1
	pid=$(printf '%s\n' "$seen" | sed -n 's/^pid //p')
	db=$(printf '%s\n' "$seen" | sed -n 's/^db //p')
	if [ -z "$db" ]; then # 沒有印資料庫的無從核對，只認目前環境連到的
		[ -z "$via" ]
		return
	fi
	[ "$db" = "$HOME/.local/share/$1/$1.db" ] || [ "$db" -ef "$HOME/.local/share/$1/$1.db" ]
}

# <名稱>：找這個 HOME 執行中的 daemon，依序用目前的環境、/run/user/<uid>、沒有 XDG_RUNTIME_DIR 三種試。找到時記下 $via、$pid 與
# 啟動方式 $mode。先找服務：0.2.1 起的 null 不管哪種環境都連得到 daemon（ARC-D31），連得到不代表這個環境也找得到 systemd。
reach() {
	prev=$via
	for mode in service cli; do
		for via in '' run none; do
			case $via in
			run) [ -d "/run/user/$(id -u)" ] || continue ;;
			none) [ -n "${XDG_RUNTIME_DIR:-}" ] || continue ;;
			esac
			case $mode in
			service) ! service_active "$1" || return 0 ;;
			cli) ! daemon_running "$1" || return 0 ;;
			esac
		done
	done
	via=$prev
	return 1
}

# <鎖檔>：還有程序握著它。
locked() {
	[ -f "$1" ] && command -v flock >/dev/null 2>&1 && ! flock -n "$1" true
}

# <名稱>：資料庫鎖還被握著，也就是這個 HOME 的 daemon 還在，不管連不連得到（ARC-1）。
held() {
	locked "$(lock_file "$1")"
}

# 停機前記下的 daemon（$pid、$exe）還在不在。比對執行檔，避免 PID 被別的程序重用。
alive() {
	[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$(readlink "/proc/$pid/exe" 2>/dev/null)" = "$exe" ]
}

# <名稱>：停掉執行中的 daemon。停下來沒有，看程序是不是真的退出，不看停機指令的結束碼（daemon 收尾時，回應可能送不出來）。
# 從下指令前就記下啟動方式，之後不論怎麼中止，都會把它啟動回來。
stop_running() {
	[ -x "$dir/$1" ] || return 0
	if ! reach "$1"; then
		held "$1" || return 0
		# 還在跑，但三種環境都連不到（例如 socket 檔被刪）。0.2.1 起的 null 會照鎖檔找到它、用訊號停掉；舊的做不到，就不能換檔。
		say "停止連不上的 daemon…"
		timeout 120 "$dir/$1" daemon stop </dev/null >/dev/null 2>&1 && ! held "$1" ||
			die "daemon 還在執行，但從這個終端機連不到它；請在原本啟動它的環境執行 $1 daemon stop，再重新執行這個腳本。目前的安裝沒有動"
		was=$1
		restart=cli
		return 0
	fi
	exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || exe=
	was=$1
	restart=$mode
	stopped=1
	if [ "$mode" = service ]; then
		say "停止 daemon（systemd user 服務 $1.service）…"
		with timeout 120 systemctl --user stop "$1.service" </dev/null >/dev/null 2>&1 || stopped=
	else
		say "停止執行中的 daemon…"
		with timeout 120 "$dir/$1" daemon stop </dev/null >/dev/null 2>&1 || stopped=
	fi
	[ -n "$stopped$pid" ] || die "無法停止 daemon；目前的安裝沒有動"
	n=0
	while alive; do
		[ "$n" -lt 100 ] || die "daemon（pid ${pid}）沒有在時限內停止；目前的安裝沒有動"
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
		service) with systemctl --user start "$was.service" </dev/null || started= ;;
		cli) with "$dir/$was" daemon start </dev/null || started= ;;
		esac
	fi
	restart=
	[ -n "$started" ]
}

# <設定檔> <sed 指令>：改寫 shell 設定檔（保留原檔的權限與連結）。寫不進去就記下來，回傳失敗。
edit_rc() {
	edited=1
	if ! { sed "$2" "$1" >"$1.null.$$" && cat "$1.null.$$" >"$1"; } 2>/dev/null; then
		edited=
		left="$left  $1 裡的 PATH 設定$nl"
	fi
	rm -f "$1.null.$$"
	[ -n "$edited" ]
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
	# 舊 daemon 在跑、但從這裡連不到：不能在它底下搬資料。
	if held "$OLD" && ! reach "$OLD"; then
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
		with "$dir/null" service uninstall </dev/null >/dev/null 2>&1 || true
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
		if [ -z "$restart" ] && held null; then
			state="daemon 還在執行"
		elif [ -z "$restart" ]; then
			state="daemon 已停止"
		elif start_again >&2; then
			state="daemon 還在執行"
			[ "$mode" != service ] || state="${state}，但開機自動啟動可能已經取消"
		else
			state="daemon 沒有重新啟動"
		fi
		say "null 移除：沒有移除完（${state}）；排除問題後重跑一次 --uninstall，就會繼續移除" >&2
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
		with systemctl --user daemon-reload </dev/null >/dev/null 2>&1 || true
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
		with "$dir/$OLD" service uninstall </dev/null >/dev/null 2>&1 || left="$left  $unit$nl"
		reload_units
	fi
	# 舊 daemon 停止後還留著 socket 鎖；沒有 XDG_RUNTIME_DIR 時 socket 在狀態目錄，已跟著改名。自己的已經停了，socket 鎖還被握著
	# 就是別的 HOME 正在用同一個位置，不能刪。
	run=${XDG_RUNTIME_DIR:-$HOME/.local/state}/$OLD
	drop "$HOME/.local/share/null/${OLD}d.lock" "$HOME/.local/state/null/${OLD}d.sock" "$HOME/.local/state/null/${OLD}d.sock.lock"
	if ! locked "$run/${OLD}d.sock.lock"; then
		drop "$run/${OLD}d.sock" "$run/${OLD}d.sock.lock" "$run/client-start.lock"
		rmdir "$run" 2>/dev/null || true
	fi
	for f in $RC_FILES; do
		f=$HOME/$f
		if [ -f "$f" ] && grep -qF "# $OLD-install" "$f"; then
			if grep -qF "$MARK" "$f"; then
				edit_rc "$f" "/# $OLD-install/d" || true
			else
				edit_rc "$f" "s/# $OLD-install/$MARK/" || true
			fi
		fi
	done
	drop "$dir/${OLD}d" "$dir/$OLD"
}

# 整理 $tag 的寫法（可以不帶 v）；不是版本就中止。
check_tag() {
	tag=$(printf '%s' "$tag" | tr -d '[:space:]')
	case $tag in
	[0-9]*) tag=v$tag ;;
	esac
	case $tag in
	*[!0-9A-Za-z.+-]*) ;;
	v[0-9]*) return 0 ;;
	esac
	die "版本格式不對：${tag}（例如 v0.2.0）"
}

# 決定版本 $tag 與下載位置 $assets。
find_release() {
	if [ -n "${NULL_DOWNLOAD_BASE:-}" ]; then
		base=${NULL_DOWNLOAD_BASE%/}
		latest_url=$base/LATEST
	else
		base=
		latest_url=https://raw.githubusercontent.com/$REPO/main/LATEST
	fi
	if [ -z "$tag" ]; then
		tag=$(curl -fsSL "$latest_url") || die "讀不到目前的版本（${latest_url}）"
		check_tag
	fi
	if [ -n "$base" ]; then
		assets=$base/$tag
	else
		assets=https://github.com/$REPO/releases/download/$tag
	fi
}

# 下載這一版的 SHA256SUMS 到暫存目錄。
fetch_sums() {
	curl -fsSL -o "$tmp/SHA256SUMS" "$assets/SHA256SUMS" || die "下載失敗：$assets/SHA256SUMS"
}

# <檔名>：SHA256SUMS 裡的值；沒有列就是空的。
listed() {
	awk -v f="$1" '$2 == f || $2 == "*" f { print $1; exit }' "$tmp/SHA256SUMS"
}

# <檔案>：算 SHA256。舊的 macOS 只有 shasum。
sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1"
	else
		shasum -a 256 "$1"
	fi | awk '{ print $1 }'
}

# 使用者的字型目錄。
font_dir() {
	if [ "$(uname -s)" = Darwin ]; then
		printf '%s\n' "$HOME/Library/Fonts"
		return
	fi
	case ${XDG_DATA_HOME:-} in
	/*) printf '%s\n' "${XDG_DATA_HOME%/}/fonts" ;;
	*) printf '%s\n' "$HOME/.local/share/fonts" ;;
	esac
}

# 已經有 Null Retro：在使用者的字型目錄，或裝在別處（系統層級）但查得到。/Library/Fonts 是 macOS 的，那裡通常沒有 fc-list。
has_font() {
	exists "$fonts/$FONT" || exists "/Library/Fonts/$FONT" ||
		[ -n "$(fc-list 'Null Retro' family </dev/null 2>/dev/null)" ]
}

update_font_cache() {
	if command -v fc-cache >/dev/null 2>&1; then
		fc-cache "$fonts" </dev/null >/dev/null 2>&1 || true
	fi
}

# 下載、核對、放好字型（$tmp 裡要先有 SHA256SUMS）。失敗時把原因寫在 $why，不留下檔案。
fetch_font() {
	say "下載終端機字型 Null Retro…"
	if ! curl -fsSL --connect-timeout 20 --max-time 300 -o "$tmp/$FONT" "$assets/$FONT"; then
		why="下載失敗：$assets/$FONT"
		return 1
	fi
	if [ "$(sha256 "$tmp/$FONT")" != "$(listed "$FONT")" ]; then
		why="檔案校驗不符（$FONT 的 SHA256 與 SHA256SUMS 不一致）"
		return 1
	fi
	if ! mkdir -p "$fonts" 2>/dev/null || ! replace "$tmp/$FONT" "$fonts/$FONT" 644; then
		why="無法寫入 $fonts"
		return 1
	fi
	update_font_cache
}

install() {
	# 1. 平台與必要的指令
	os=$(uname -s) || die "缺少必要的指令： uname（請先安裝）"
	case $os in
	Linux) ;;
	Darwin)
		die "null 目前只支援 Linux，不能裝在 macOS。要在這台 Mac 裝終端機字型 Null Retro，請執行：
  curl -fsSL $SCRIPT_URL | sh -s -- --font"
		;;
	*) die "目前只支援 Linux（這台是 ${os}）" ;;
	esac
	missing=
	for c in curl tar sha256sum; do
		command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
	done
	[ -z "$missing" ] || die "缺少必要的指令：${missing}（請先安裝）"
	arch=$(uname -m)
	case $arch in
	x86_64) target=x86_64-unknown-linux-gnu ;;
	aarch64 | arm64) target=aarch64-unknown-linux-gnu ;;
	*) die "目前只支援 x86_64 與 aarch64（arm64），這台是 $arch" ;;
	esac

	# 2. 版本與下載來源
	find_release
	pkg=null-$tag-$target.tar.gz

	tmp=$(mktemp -d "${TMPDIR:-/tmp}/null-install.XXXXXX")
	say "下載 null ${tag}（${target}）…"
	curl -fsSL -o "$tmp/$pkg" "$assets/$pkg" || die "下載失敗：$assets/$pkg"
	fetch_sums
	expected=$(listed "$pkg")
	[ -n "$expected" ] || die "SHA256SUMS 裡沒有 ${pkg}，已中止；目前的安裝沒有動"
	[ "$expected" = "$(sha256 "$tmp/$pkg")" ] || die "檔案校驗不符（$pkg 的 SHA256 與 SHA256SUMS 不一致），已中止；目前的安裝沒有動"

	mkdir "$tmp/pkg"
	tar -xzf "$tmp/$pkg" -C "$tmp/pkg" || die "解壓縮失敗：$pkg"
	for b in null nulld; do
		[ -f "$tmp/pkg/$b" ] || die "壓縮檔裡缺少 ${b}，已中止"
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
		replace "$tmp/pkg/$b" "$dir/$b" 755 || die "無法寫入 $dir/${b}；處理後重跑安裝"
	done
	# 舊版裝成服務的：先裝好新服務檔才算提交，之後才移除舊的，任何時候都至少有一份有效的服務檔
	if [ -n "$moved" ] && exists "$(unit_file "$OLD")"; then
		exists "$(unit_file null)" || unit_added=1
		with "$dir/null" service install </dev/null >/dev/null || die "無法把新版裝成服務"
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

	# 6. PATH：之後新開的 zsh 與 bash 都要找得到。只看設定檔，不看這個終端機的 PATH：這裡有，不代表新開的也有（REL-D6）。
	# 寫的那一行自己先看 PATH 裡有沒有，巢狀的 shell 不會重複加。
	if [ "$dir" = "$HOME/.local/bin" ]; then
		p='$HOME/.local/bin'
	else
		p=$dir
	fi
	line="case \":\$PATH:\" in *\":$p:\"*) ;; *) export PATH=\"$p:\$PATH\" ;; esac $MARK"
	wrote=
	unwritten=
	login=${SHELL:-}
	login=${login##*/}
	again=開新的終端機 # 怎樣才會讀到：.zshenv 與 .bashrc 每個新終端機都讀，.profile 只有登入時讀
	# zsh 每次啟動都讀 .zshenv。現在沒裝 zsh 也寫，之後才裝的不必重跑。
	add_path "$HOME/.zshenv"
	# bash 登入時讀的 .profile 本來就會加時不寫：.profile 先載入 .bashrc、再自己加一次，PATH 會有兩個相同的項目
	# （M6-A-r1#2）。有 .bash_profile 或 .bash_login 時，bash 不讀 .profile。
	if [ "$login" = bash ] || exists "$HOME/.bashrc"; then
		if [ -e "$HOME/.bash_profile" ] || [ -e "$HOME/.bash_login" ] || ! profile_adds; then
			add_path "$HOME/.bashrc"
		elif [ "$login" = bash ]; then
			again=重新登入
		fi
	fi
	case $login in
	bash | zsh) ;;
	*)
		profile_adds || add_path "$HOME/.profile"
		again=重新登入
		;;
	esac

	# 7. 終端機字型：沒有才裝，裝不成也不影響安裝（20 FC-5）。舊版的發行檔沒有附，就略過
	font=
	fonts=$(font_dir)
	if [ -n "$(listed "$FONT")" ] && ! has_font; then
		if fetch_font; then
			font=added
		else
			font=failed
		fi
	fi

	# 8. 結果
	version=$("$dir/null" --version </dev/null 2>/dev/null) || version="null $tag"
	say ""
	say "已安裝 $version 到 $dir"
	if [ -n "$moved" ]; then
		if [ -n "$left" ]; then
			old="舊版還有項目沒能清掉，列在下面"
		else
			old="舊版已移除"
		fi
		say "已從舊版（${OLD}）搬移：設定、資料、服務商登入都保留，${old}。以後執行 null。"
		say "各專案資料夾裡的 .$OLD/ 沒有動；有用到的話，請自行改名成 .null/。"
	elif [ -n "$upgraded" ]; then
		say "這次是升級：daemon 已先停止、換檔後重新啟動；資料沒有動。"
	fi
	if [ -n "$wrote" ]; then
		printf '已在這些設定檔加入 PATH 設定：\n%s' "$wrote"
	fi
	if [ -n "$unwritten" ]; then
		printf '這些設定檔寫不進去：\n%s請自行在檔案最後加上這一行：\n  %s\n' "$unwritten" "$line" >&2
	fi
	case ":$PATH:" in
	*":$dir:"*) ;;
	*)
		say "這個終端機還找不到 null：請${again}，或先在這裡執行："
		say "  export PATH=\"$dir:\$PATH\""
		;;
	esac
	if [ -n "$left" ]; then
		printf '以下舊版項目沒能清掉，請自行移除：\n%s' "$left" >&2
	fi
	case $font in
	added)
		say "已安裝終端機字型 Null Retro：$fonts/$FONT"
		say "要在終端機的設定選 Null Retro 才會換。用 SSH 連到這台時，字型要裝在顯示畫面的那一台（例如你的 Mac），在那裡執行："
		say "  curl -fsSL $SCRIPT_URL | sh -s -- --font"
		;;
	failed) say "終端機字型 Null Retro 沒有裝成：${why}。不影響 null；重跑安裝會再試一次。" >&2 ;;
	esac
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
			with "$dir/null" service uninstall </dev/null || die "無法移除服務檔 $(unit_file null)"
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
	for rc in $RC_FILES; do
		rc=$HOME/$rc
		if [ -f "$rc" ] && grep -qF "$MARK" "$rc"; then
			edit_rc "$rc" "/$MARK/d" || continue
			say "已從 $rc 移除 PATH 設定"
			# 安裝時建立的 .zshenv 刪完是空的，不留；連結是用戶自己放的，不動。
			if [ "$rc" = "$HOME/.zshenv" ] && [ ! -s "$rc" ] && [ ! -L "$rc" ]; then
				rm -f "$rc" 2>/dev/null || true
			fi
		fi
	done
	fonts=$(font_dir)
	if exists "$fonts/$FONT"; then
		if rm -f "$fonts/$FONT" 2>/dev/null; then
			say "已移除終端機字型 $fonts/$FONT"
			update_font_cache
		else
			left="$left  $fonts/$FONT$nl"
		fi
	elif [ -d "$fonts" ] && [ ! -x "$fonts" ]; then
		left="$left  ${fonts}（進不去，不知道裡面有沒有 ${FONT}）$nl"
	fi
	if [ -n "$left" ]; then
		printf '以下項目沒能改寫或移除，請自行處理：\n%s' "$left" >&2
	fi
	if [ -n "$found" ]; then
		say "已移除 $dir 裡的 null 與 nulld。"
	elif ! foreign; then
		say "$dir 裡沒有 null。"
	fi
	say "資料與設定都保留在 $HOME/.local/share/null 與 $HOME/.config/null；不需要的話請自行刪除。"
}

# 只裝字型（--font）：給顯示畫面的那一台用，主要是 macOS，所以不檢查平台，也不碰 null、設定檔與 daemon。
install_font() {
	command -v curl >/dev/null 2>&1 || die "缺少必要的指令： curl（請先安裝）"
	command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 ||
		die "缺少必要的指令： sha256sum 或 shasum（請先安裝）"
	fonts=$(font_dir)
	if has_font; then
		say "已經有 Null Retro，沒有動。"
	else
		find_release
		tmp=$(mktemp -d "${TMPDIR:-/tmp}/null-install.XXXXXX")
		fetch_sums
		[ -n "$(listed "$FONT")" ] || die "$tag 沒有附字型（v0.5.0 起才有）"
		fetch_font || die "字型沒有裝成：$why"
		say "已安裝 Null Retro：$fonts/$FONT"
	fi
	say "要在終端機的設定選 Null Retro 才會換；已經開著的終端機可能要重開才看得到。"
}

main() {
	action=
	tag=
	while [ $# -gt 0 ]; do
		case $1 in
		--uninstall | --font)
			[ -z "$action" ] || die "--uninstall 與 --font 只能選一個，而且只能給一次；沒有做任何動作"
			action=${1#--}
			;;
		--version)
			[ -z "$tag" ] || die "--version 只能給一次；沒有做任何動作"
			case ${2:-} in
			'' | -*) die "--version 後面要接版本，例如 v0.2.0" ;;
			esac
			tag=$2
			check_tag
			shift
			;;
		*) die "不認得的參數：$1（可用：--version v<x.y.z>、--uninstall、--font）" ;;
		esac
		shift
	done
	if [ "$action" = uninstall ] && [ -n "$tag" ]; then
		die "--uninstall 不能指定版本；沒有做任何動作"
	fi
	# 只裝字型時和安裝目錄無關，$dir 維持空的。
	if [ "$action" != font ]; then
		dir=${NULL_INSTALL_DIR:-$HOME/.local/bin}
		case $dir in
		/*) dir=${dir%/} ;;
		*) die "NULL_INSTALL_DIR 要是絕對路徑" ;;
		esac
	fi
	trap cleanup EXIT
	trap 'exit 1' HUP INT TERM
	case $action in
	uninstall) uninstall ;;
	font) install_font ;;
	*) install ;;
	esac
	finished=1
}

# 整個腳本讀完才執行（`curl … | sh` 時，子程序不會讀走還沒執行的腳本內容）。
main "$@"
