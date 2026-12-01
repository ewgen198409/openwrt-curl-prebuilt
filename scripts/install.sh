#!/bin/sh
# Local installer for prebuilt curl with HTTP/3 (QUIC) support.
# Runs directly on the OpenWrt router.
#
# One-liner:
#   wget -O /tmp/curl-h3-install.sh \
#     https://raw.githubusercontent.com/ewgen198409/openwrt-curl-prebuilt/main/scripts/install.sh \
#     && sh /tmp/curl-h3-install.sh
#
# Optional arguments:
#   sh /tmp/curl-h3-install.sh [version] [tag] [arch]
#   version - release tag (default: latest GitHub release)
#   tag     - openwrt-24.10 / openwrt-25.12 (default: detected)
#   arch    - package architecture (default: detected from /etc/openwrt_release)

set -eu

REPO='ewgen198409/openwrt-curl-prebuilt'
RAW="https://raw.githubusercontent.com/$REPO/main/scripts/install.sh"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

VERSION="${1:-}"
TAG="${2:-}"
ARCH="${3:-}"

line() { printf '%*s\n' 64 '' | tr ' ' "$1"; }
header() {
	line '='
	printf '%b\n' "${BLUE}  openwrt-curl-prebuilt  |  HTTP/3 / QUIC installer${NC}"
	printf '%b\n' "${CYAN}  repo: https://github.com/$REPO${NC}"
	printf '%b\n' "${CYAN}  raw:  $RAW${NC}"
	line '='
}
info() { printf '%b\n' "${GREEN}[*]${NC} $*"; }
warn() { printf '%b\n' "${YELLOW}[!]${NC} $*"; }
fail() { printf '%b\n' "${RED}[x]${NC} $*" >&2; exit 1; }

TOTAL=8
STEP=0
bar() {
	_p=$1; _msg=$2; _w=28
	_filled=$(( _p * _w / 100 ))
	_empty=$(( _w - _filled ))
	printf '\r  ['
	_i=0
	while [ "$_i" -lt "$_filled" ]; do printf '#'; _i=$((_i + 1)); done
	_i=0
	while [ "$_i" -lt "$_empty" ]; do printf '-'; _i=$((_i + 1)); done
	printf '] %3d%%  %s' "$_p" "$_msg"
	if [ "$_p" -ge 100 ]; then printf '\n'; fi
	return 0
}
step() { STEP=$((STEP + 1)); bar $(( STEP * 100 / TOTAL )) "$1"; }

fetch() {
	_url="$1"; _out="$2"
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --max-time 300 -o "$_out" "$_url"
	else
		wget -q -O "$_out" "$_url"
	fi
}

header

step 'Detecting router'
if [ -f /etc/openwrt_release ]; then
	. /etc/openwrt_release
else
	fail '/etc/openwrt_release not found - is this OpenWrt?'
fi
DETECTED_ARCH="${DISTRIB_ARCH:-}"
DETECTED_RELEASE="${DISTRIB_RELEASE:-}"
[ -z "$ARCH" ] && ARCH="$DETECTED_ARCH"
[ -n "$ARCH" ] || fail 'Cannot detect architecture, pass it as the 3rd argument'

if [ -z "$TAG" ]; then
	case "$DETECTED_RELEASE" in
		24.10*) TAG='openwrt-24.10' ;;
		25.12*) TAG='openwrt-25.12' ;;
		*)
			_minor=$(printf '%s' "$DETECTED_RELEASE" | cut -d. -f1,2)
			TAG="openwrt-$_minor"
			warn "Unknown release '$DETECTED_RELEASE', assuming $TAG"
			;;
	esac
fi

if command -v apk >/dev/null 2>&1; then
	PKG_TYPE='apk'
elif command -v opkg >/dev/null 2>&1; then
	PKG_TYPE='ipk'
else
	fail 'Neither apk nor opkg found'
fi

info "arch:    $ARCH   (detected: ${DETECTED_ARCH:-unknown})"
info "release: ${DETECTED_RELEASE:-unknown} -> $TAG"
info "manager: $PKG_TYPE"

step 'Resolving latest release version'
if [ -z "$VERSION" ]; then
	TMP_JSON=$(mktemp)
	fetch "https://api.github.com/repos/$REPO/releases/latest" "$TMP_JSON" || true
	VERSION=$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "$TMP_JSON" | head -1 || true)
	rm -f "$TMP_JSON"
fi
[ -n "$VERSION" ] || fail 'Cannot resolve release version, pass it as the 1st argument'
info "version: $VERSION"

ARCHIVE="curl-${VERSION}-${TAG}-${ARCH}.tar.gz"
URL="https://github.com/$REPO/releases/download/$VERSION/$ARCHIVE"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

step 'Downloading release archive'
info "GET $ARCHIVE"
if ! fetch "$URL" "$TMP/$ARCHIVE"; then
	LEGACY="curl-${VERSION}-${ARCH}.tar.gz"
	warn "Tagged archive not found, trying legacy $LEGACY"
	fetch "https://github.com/$REPO/releases/download/$VERSION/$LEGACY" "$TMP/$ARCHIVE" \
		|| fail "Download failed: $URL"
fi
tar -xzf "$TMP/$ARCHIVE" -C "$TMP"
PKG_DIR="$TMP/packages_ci"
[ -d "$PKG_DIR" ] || fail 'Archive does not contain packages_ci/'
info 'Archive unpacked'

step 'Installing packages'
if [ "$PKG_TYPE" = 'apk' ]; then
	apk add --allow-untrusted --force-non-repository --force-reinstall \
		--force-overwrite "$PKG_DIR"/*.apk >/dev/null
else
	# opkg: install dependencies from local IPKs first.
	DEPS=''
	for f in "$PKG_DIR"/*.ipk; do
		[ -f "$f" ] || continue
		case "$(basename "$f")" in
			curl_*.ipk|libcurl4_*.ipk) continue ;;
		esac
		DEPS="$DEPS $f"
	done
	if [ -n "$DEPS" ]; then
		# shellcheck disable=SC2086
		opkg install --force-depends $DEPS >/dev/null
	fi
	info 'Dependencies installed'

	curl_ipk=$(find "$PKG_DIR" -name 'curl_*.ipk' | head -1)
	libcurl_ipk=$(find "$PKG_DIR" -name 'libcurl4_*.ipk' | head -1)
	[ -n "$curl_ipk" ] && [ -n "$libcurl_ipk" ] \
		|| fail 'curl/libcurl IPK not found in archive'

	mkdir -p "$TMP/extract/curl" "$TMP/extract/libcurl"
	tar -xzf "$curl_ipk" -C "$TMP/extract/curl"
	tar -xzf "$TMP/extract/curl/data.tar.gz" -C "$TMP/extract/curl"
	tar -xzf "$libcurl_ipk" -C "$TMP/extract/libcurl"
	tar -xzf "$TMP/extract/libcurl/data.tar.gz" -C "$TMP/extract/libcurl"

	cp /usr/bin/curl /usr/bin/curl.bak-http3 2>/dev/null || true
	cp "$TMP/extract/curl/usr/bin/curl" /usr/bin/curl
	cp "$TMP/extract/libcurl/usr/lib/libcurl.so.4.8.0" /usr/lib/libcurl.so.4.8.0
	chmod 755 /usr/bin/curl
	chmod 644 /usr/lib/libcurl.so.4.8.0
	[ -e /usr/lib/libcurl.so.4 ] || ln -s libcurl.so.4.8.0 /usr/lib/libcurl.so.4
fi

step 'Verifying HTTP/3 support'
info 'curl version:'
curl -V | head -3
if curl -V | grep -q ngtcp2; then
	line '='
	printf '%b\n' "${GREEN}  DONE: curl with HTTP/3 (QUIC) is installed${NC}"
	line '='
else
	fail 'ngtcp2 not found in curl -V'
fi

step 'Checking OpenSSL and DNS'
OPENSSL_CHECK_OK=1
if ! command -v openssl >/dev/null 2>&1 || ! openssl version >"$TMP/openssl-check.out" 2>&1; then
	OPENSSL_CHECK_OK=0
	warn 'OpenSSL startup check failed:'
	[ ! -s "$TMP/openssl-check.out" ] || cat "$TMP/openssl-check.out"
fi

if command -v host >/dev/null 2>&1; then
	if ! host -t A google.com 1.1.1.1 >"$TMP/host-check.out" 2>&1; then
		OPENSSL_CHECK_OK=0
		warn 'DNS check with host failed:'
		cat "$TMP/host-check.out"
	fi
else
	warn 'host command not found; skipping DNS utility check'
fi

if [ "$OPENSSL_CHECK_OK" -eq 0 ]; then
	warn 'The OpenSSL/DNS checks failed. OpenWrt may have incompatible enabled OpenSSL engines (devcrypto, afalg, padlock).'
	if [ -f /etc/config/openssl ] && command -v uci >/dev/null 2>&1 \
		&& [ -x /etc/init.d/openssl ] && [ -t 0 ]; then
		printf '%s' 'Disable these three engines in /etc/config/openssl and restart OpenSSL? [y/N] '
		read -r answer || answer=''
		case "$answer" in
			y|Y|yes|YES|Yes)
				OPENSSL_BACKUP="/etc/config/openssl.bak-curl-install-$(date +%Y%m%d-%H%M%S)"
				if cp -p /etc/config/openssl "$OPENSSL_BACKUP"; then
					info "Saved OpenSSL config backup: $OPENSSL_BACKUP"
					uci set openssl.devcrypto.enabled=0
					uci set openssl.afalg.enabled=0
					uci set openssl.padlock.enabled=0
					uci commit openssl
					/etc/init.d/openssl restart >/dev/null 2>&1 || true
					if openssl version >"$TMP/openssl-check.out" 2>&1 \
						&& { ! command -v host >/dev/null 2>&1 \
							|| host -t A google.com 1.1.1.1 >"$TMP/host-check.out" 2>&1; }; then
						info 'OpenSSL and DNS checks now pass'
					else
						warn 'Checks still fail; restoring the previous OpenSSL config'
						cp -p "$OPENSSL_BACKUP" /etc/config/openssl
						uci commit openssl
						/etc/init.d/openssl restart >/dev/null 2>&1 || true
						warn "Previous config restored from $OPENSSL_BACKUP"
						[ ! -s "$TMP/openssl-check.out" ] || cat "$TMP/openssl-check.out"
						[ ! -s "$TMP/host-check.out" ] || cat "$TMP/host-check.out"
					fi
				else
					warn 'Could not back up /etc/config/openssl; leaving it unchanged'
				fi
				;;
			*)
				info 'No OpenSSL settings changed'
				;;
		esac
	else
		info 'Automatic repair is unavailable in this non-interactive or non-UCI environment; no OpenSSL settings changed'
	fi
else
	info 'OpenSSL and DNS checks passed'
fi

info 'Cleaning up temporary files'
rm -rf "$TMP"
rm -f /tmp/curl-h3-install.sh
exit 0
