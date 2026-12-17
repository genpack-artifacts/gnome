#!/bin/sh
# ref: opencode/files/build.d/opencode-desktop.sh
set -e

# xdg-desktop-portal がインストールされていればGUIアーティファクトとみなして
# デスクトップ版 (ネイティブ Rust/Rune) をインストールする。無ければ何もしない。
if ! require-installed sys-apps/xdg-desktop-portal; then
    echo "sys-apps/xdg-desktop-portal is not installed. Skipping opencode desktop."
    exit 0
fi

ARCH=$(uname -m)
case "$ARCH" in
    x86_64)
        TARGET=amd64
        ;;
    aarch64)
        TARGET=arm64
        ;;
    *)
        echo "Unsupported architecture: $ARCH. Skipping opencode desktop installation."
        exit 0
        ;;
esac

# v2系の最新安定版を追う。
# GitHub の /releases/latest は v2 公開後も v1 系に固定されているため、
# /releases を巡回して draft/prerelease でない v2.* タグの最新を取る。
# JSON の解析には genpack/base で保証されている python を使う。
version=""
page=1
while [ "$page" -le 10 ]; do
    parsed=$(download "https://api.github.com/repos/anomalyco/opencode/releases?per_page=100&page=${page}" | python -c '
import json, re, sys
releases = json.load(sys.stdin)
rel = next((r for r in releases
            if not r.get("draft") and not r.get("prerelease")
            and re.match(r"^v2\.\d", r.get("tag_name") or "")), None)
print(rel["tag_name"] if rel else "")
print(len(releases) if isinstance(releases, list) else 0)
')
    found=$(printf '%s\n' "$parsed" | sed -n '1p')
    count=$(printf '%s\n' "$parsed" | sed -n '2p')
    if [ -n "$found" ]; then
        version=${found#v}
        break
    fi
    if [ "${count:-0}" -lt 100 ]; then
        break
    fi
    page=$((page + 1))
done
if [ -z "$version" ]; then
    echo "could not determine latest v2 release of anomalyco/opencode" >&2
    exit 1
fi

echo "Downloading opencode v${version} desktop (linux-${TARGET})..."
rm -rf /tmp/opencode-desktop
mkdir /tmp/opencode-desktop
cd /tmp/opencode-desktop
download "https://github.com/anomalyco/opencode/releases/download/v${version}/opencode-desktop-linux-${TARGET}.deb" > opencode-desktop.deb
# .debはarアーカイブ。payload(data.tar.xz)をdeb内の構造のまま/に展開する
ar x opencode-desktop.deb
tar xJf data.tar.xz -C /

# --- v2.6.0+: ネイティブ デスクトップバイナリの退避 ---
#
# .deb は デスクトップ本体を /usr/bin/opencode に置き、/opt/OpenCode/ai.opencode
# をそれへの symlink として配置する。一方 opencode.sh は CLI/TUI を
# /usr/bin/opencode に設置する (build.d はファイル名のアルファベット順で実行され、
# "opencode-desktop.sh" は "opencode.sh" より前)。このままでは CLI が
# デスクトップ本体を上書きしてしまうため、デスクトップ本体を正規の場所
# /opt/OpenCode/ai.opencode (実体) へ退避し .desktop の Exec を書き換える。
#
# デスクトップ本体は glibc (libc/libm/libdl/libpthread/librt) のみ動的リンクで
# RUNPATH を持たないため /opt/OpenCode/ から正常に動作する (実機確認済み)。
# 実行時に CLI を /usr/local/bin/opencode と /usr/bin/opencode から探索するが、
# opencode.sh が後者 (/usr/bin/opencode) を提供する。

# .deb のレイアウト想定: /usr/bin/opencode = 実体, /opt/OpenCode/ai.opencode = symlink
# レイアウトが変わっていたら静かに壊れたイメージを作らずここで止める
if [ ! -f /usr/bin/opencode ] || [ ! -L /opt/OpenCode/ai.opencode ]; then
    echo "unexpected .deb layout: expected /usr/bin/opencode (file) and /opt/OpenCode/ai.opencode (symlink)" >&2
    exit 1
fi

rm /opt/OpenCode/ai.opencode
mv /usr/bin/opencode /opt/OpenCode/ai.opencode

# .desktop の Exec を退避先へ書き換える (両ファイルとも Exec=/usr/bin/opencode %u)
sed -i 's|^Exec=/usr/bin/opencode |Exec=/opt/OpenCode/ai.opencode |' \
    /usr/share/applications/ai.opencode.desktop.desktop \
    /usr/share/applications/opencode-desktop.desktop

# .deb には CLI のコピーが /usr/share/opencode/opencode-cli として同梱されている
# (TUI tarball の opencode とバイト同一, ~256MiB)。opencode.sh が CLI を
# /usr/bin/opencode に設置するため、イメージサイズ節約のために削除する。
# (opencode-cli.version / apparmor-profile は数KBなので残す)
rm -f /usr/share/opencode/opencode-cli

cd /
rm -rf /tmp/opencode-desktop