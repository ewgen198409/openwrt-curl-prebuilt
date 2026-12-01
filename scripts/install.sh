#!/bin/sh
# Install prebuilt curl with HTTP/3 support on an OpenWrt router.
#
# Usage:
#   scripts/install.sh [version] [tag] [arch] [host]
#
# Defaults:
#   version - latest release tag of ewgen198409/openwrt-curl-prebuilt
#   tag     - openwrt-24.10
#   arch    - x86_64
#   host    - root@192.168.1.1
#
# Environment:
#   SSHPASS - ssh password (used with sshpass -e when available)

set -eu

REPO='ewgen198409/openwrt-curl-prebuilt'
VERSION="${1:-}"
TAG="${2:-openwrt-24.10}"
ARCH="${3:-x86_64}"
HOST="${4:-root@192.168.1.1}"

if [ -z "$VERSION" ]; then
	if command -v gh >/dev/null 2>&1; then
		VERSION=$(gh api "repos/$REPO/releases/latest" --jq .tag_name 2>/dev/null || true)
	fi
	[ -n "$VERSION" ] || {
		echo 'Cannot determine version: pass it as the first argument' >&2
		exit 1
	}
fi

case "$TAG" in
	openwrt-24.10|openwrt-25.12) ;;
	24.10|25.12) TAG="openwrt-$TAG" ;;
	*) echo "Unsupported tag: $TAG (use openwrt-24.10 or openwrt-25.12)" >&2; exit 1 ;;
esac

ARCHIVE="curl-${VERSION}-${TAG}-${ARCH}.tar.gz"
URL="https://github.com/$REPO/releases/download/$VERSION/$ARCHIVE"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

echo "Downloading $URL"
if ! curl -fsSL --max-time 300 -o "$TMP/$ARCHIVE" "$URL"; then
	LEGACY="curl-${VERSION}-${ARCH}.tar.gz"
	echo "Tagged archive not found, trying legacy $LEGACY"
	curl -fsSL --max-time 300 -o "$TMP/$ARCHIVE" \
		"https://github.com/$REPO/releases/download/$VERSION/$LEGACY"
fi
mkdir -p "$TMP/pkg"
tar -xzf "$TMP/$ARCHIVE" -C "$TMP/pkg"

if command -v sshpass >/dev/null 2>&1 && [ -n "${SSHPASS:-}" ]; then
	SSH='sshpass -e ssh -o StrictHostKeyChecking=no'
else
	SSH='ssh -o StrictHostKeyChecking=no'
fi

ssh_cmd() {
	# shellcheck disable=SC2086
	$SSH "$HOST" "$@"
}

echo "Checking $HOST"
if ssh_cmd 'command -v apk >/dev/null 2>&1'; then
	PKG_TYPE='apk'
else
	PKG_TYPE='ipk'
fi
echo "Package manager: $PKG_TYPE"

if [ "$PKG_TYPE" = 'apk' ]; then
	for f in "$TMP"/pkg/packages_ci/*.apk; do
		[ -f "$f" ] || continue
		base=$(basename "$f")
		sshpass -e ssh -o StrictHostKeyChecking=no "$HOST" "cat > /tmp/$base" < "$f" 2>/dev/null || \
			ssh -o StrictHostKeyChecking=no "$HOST" "cat > /tmp/$base" < "$f"
	done
	ssh_cmd 'apk add --allow-untrusted /tmp/*.apk'
else
	# opkg (OpenWrt 24.10): install dependencies from local files, then copy
	# curl/libcurl binaries directly - opkg would otherwise fetch the official
	# package of the same version without HTTP/3.
	for f in "$TMP"/pkg/packages_ci/*.ipk; do
		[ -f "$f" ] || continue
		base=$(basename "$f")
		if command -v sshpass >/dev/null 2>&1 && [ -n "${SSHPASS:-}" ]; then
			sshpass -e ssh -o StrictHostKeyChecking=no "$HOST" "cat > /tmp/$base" < "$f"
		else
			ssh -o StrictHostKeyChecking=no "$HOST" "cat > /tmp/$base" < "$f"
		fi
	done

	ssh_cmd 'cd /tmp && opkg install --force-depends \
		libopenssl3_*.ipk libopenssl-conf_*.ipk libopenssl-afalg_*.ipk \
		libopenssl-devcrypto_*.ipk libnghttp2-14_*.ipk libnghttp3_*.ipk \
		libngtcp2_*.ipk' >/dev/null

	curl_ipk=$(find "$TMP/pkg/packages_ci" -name 'curl_*.ipk' | head -1)
	libcurl_ipk=$(find "$TMP/pkg/packages_ci" -name 'libcurl4_*.ipk' | head -1)
	[ -n "$curl_ipk" ] && [ -n "$libcurl_ipk" ] || {
		echo 'curl/libcurl IPK not found in archive' >&2
		exit 1
	}

	mkdir -p "$TMP/extract/curl" "$TMP/extract/libcurl"
	tar -xzf "$curl_ipk" -C "$TMP/extract/curl"
	tar -xzf "$TMP/extract/curl/data.tar.gz" -C "$TMP/extract/curl"
	tar -xzf "$libcurl_ipk" -C "$TMP/extract/libcurl"
	tar -xzf "$TMP/extract/libcurl/data.tar.gz" -C "$TMP/extract/libcurl"

	ssh_cmd 'cp /usr/bin/curl /usr/bin/curl.bak-http3 2>/dev/null || true'

	if command -v sshpass >/dev/null 2>&1 && [ -n "${SSHPASS:-}" ]; then
		sshpass -e ssh -o StrictHostKeyChecking=no "$HOST" 'cat > /usr/bin/curl' \
			< "$TMP/extract/curl/usr/bin/curl"
		sshpass -e ssh -o StrictHostKeyChecking=no "$HOST" 'cat > /usr/lib/libcurl.so.4.8.0' \
			< "$TMP/extract/libcurl/usr/lib/libcurl.so.4.8.0"
	else
		ssh -o StrictHostKeyChecking=no "$HOST" 'cat > /usr/bin/curl' \
			< "$TMP/extract/curl/usr/bin/curl"
		ssh -o StrictHostKeyChecking=no "$HOST" 'cat > /usr/lib/libcurl.so.4.8.0' \
			< "$TMP/extract/libcurl/usr/lib/libcurl.so.4.8.0"
	fi

	ssh_cmd 'chmod 755 /usr/bin/curl; chmod 644 /usr/lib/libcurl.so.4.8.0; \
		[ -e /usr/lib/libcurl.so.4 ] || ln -s libcurl.so.4.8.0 /usr/lib/libcurl.so.4'
fi

echo 'Verifying:'
ssh_cmd 'curl -V | head -3'
if ssh_cmd 'curl -V | grep -q ngtcp2'; then
	echo 'HTTP/3 (QUIC) support installed successfully'
else
	echo 'WARNING: ngtcp2 not found in curl -V' >&2
	exit 1
fi
