#!/bin/sh
# Universal installer for prebuilt curl with HTTP/3 (QUIC) support.
#
# Usage (one-liner directly from GitHub):
#   SSHPASS=<password> curl -fsSL \
#     https://raw.githubusercontent.com/ewgen198409/openwrt-curl-prebuilt/main/scripts/install.sh \
#     | sh -s -- [host] [version] [tag] [arch]
#
# Defaults:
#   host    - root@192.168.1.1
#   version - latest GitHub release tag
#   tag     - auto-detected from router OpenWrt release (24.10 / 25.12)
#   arch    - auto-detected from router DISTRIB_ARCH

set -eu

REPO='ewgen198409/openwrt-curl-prebuilt'
RAW="https://raw.githubusercontent.com/$REPO/main/scripts/install.sh"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

HOST="${1:-root@192.168.1.1}"
VERSION="${2:-}"
TAG="${3:-}"
ARCH="${4:-}"

HEADER_WIDTH=64
line() {
	printf '%*s\n' "$HEADER_WIDTH" '' | tr ' ' "$1"
}

header() {
	line '='
	printf '%b\n' "${BLUE}  openwrt-curl-prebuilt  |  HTTP/3 / QUIC installer${NC}"
	printf '%b\n' "${CYAN}  repo: https://github.com/$REPO${NC}"
	printf '%b\n' "${CYAN}  raw:  $RAW${NC}"
	line '='
}

info()  { printf '%b\n' "${GREEN}[*]${NC} $*"; }
warn()  { printf '%b\n' "${YELLOW}[!]${NC} $*"; }
fail()  { printf '%b\n' "${RED}[x]${NC} $*" >&2; exit 1; }

TOTAL=8
STEP=0
bar() {
	_p=$1
	_msg=$2
	_w=28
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
step() {
	STEP=$((STEP + 1))
	bar $(( STEP * 100 / TOTAL )) "$1"
}

if command -v sshpass >/dev/null 2>&1 && [ -n "${SSHPASS:-}" ]; then
	SSH='sshpass -e ssh -o StrictHostKeyChecking=no -n'
else
	SSH='ssh -o StrictHostKeyChecking=no -n'
fi

ssh_cmd() {
	# shellcheck disable=SC2086
	$SSH "$HOST" "$@"
}

copy_to_router() {
	_src="$1"
	_dst="$2"
	if command -v sshpass >/dev/null 2>&1 && [ -n "${SSHPASS:-}" ]; then
		sshpass -e ssh -o StrictHostKeyChecking=no "$HOST" "cat > \"$_dst\"" < "$_src"
	else
		ssh -o StrictHostKeyChecking=no "$HOST" "cat > \"$_dst\"" < "$_src"
	fi
}

header

step 'Checking router connection'
DETECT=$(ssh_cmd '. /etc/openwrt_release 2>/dev/null; printf "%s|%s" "$DISTRIB_ARCH" "$DISTRIB_RELEASE"' 2>/dev/null) \
	|| fail "Cannot connect to $HOST"
DETECTED_ARCH=${DETECT%%|*}
DETECTED_RELEASE=${DETECT#*|}
[ -z "$ARCH" ] && ARCH="$DETECTED_ARCH"
[ -n "$ARCH" ] || fail 'Cannot detect router architecture, pass it as the 4th argument'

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

if ssh_cmd 'command -v apk >/dev/null 2>&1'; then
	PKG_TYPE='apk'
else
	PKG_TYPE='ipk'
fi

info "host:    $HOST"
info "arch:    $ARCH   (detected: ${DETECTED_ARCH:-unknown})"
info "release: ${DETECTED_RELEASE:-unknown} -> $TAG"
info "manager: $PKG_TYPE"

step 'Resolving latest release version'
if [ -z "$VERSION" ]; then
	VERSION=$(curl -fsSL --max-time 30 \
		"https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
		| sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1 || true)
fi
[ -n "$VERSION" ] || fail 'Cannot resolve release version, pass it as the 2nd argument'
info "version: $VERSION"

ARCHIVE="curl-${VERSION}-${TAG}-${ARCH}.tar.gz"
URL="https://github.com/$REPO/releases/download/$VERSION/$ARCHIVE"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

step 'Downloading release archive'
info "GET $ARCHIVE"
if ! curl -fsSL --max-time 300 -o "$TMP/$ARCHIVE" "$URL"; then
	LEGACY="curl-${VERSION}-${ARCH}.tar.gz"
	warn "Tagged archive not found, trying legacy $LEGACY"
	curl -fsSL --max-time 300 -o "$TMP/$ARCHIVE" \
		"https://github.com/$REPO/releases/download/$VERSION/$LEGACY" \
		|| fail "Download failed: $URL"
fi
mkdir -p "$TMP/pkg"
tar -xzf "$TMP/$ARCHIVE" -C "$TMP/pkg"
PKG_DIR="$TMP/pkg/packages_ci"
[ -d "$PKG_DIR" ] || fail 'Archive does not contain packages_ci/'
info "Archive unpacked"

step 'Copying packages to router'
REMOTE_FILES=''
for f in "$PKG_DIR"/*."$PKG_TYPE"; do
	[ -f "$f" ] || continue
	base=$(basename "$f")
	copy_to_router "$f" "/tmp/$base"
	REMOTE_FILES="$REMOTE_FILES /tmp/$base"
done
[ -n "$REMOTE_FILES" ] || fail "No $PKG_TYPE packages found in archive"
info "Packages copied"

if [ "$PKG_TYPE" = 'apk' ]; then
	step 'Installing apk packages'
	ssh_cmd "apk add --allow-untrusted $REMOTE_FILES" >/dev/null
else
	step 'Installing dependency packages (opkg)'
	DEPS=''
	for f in "$PKG_DIR"/*.ipk; do
		[ -f "$f" ] || continue
		base=$(basename "$f")
		case "$base" in
			curl_*.ipk|libcurl4_*.ipk) continue ;;
		esac
		DEPS="$DEPS /tmp/$base"
	done
	if [ -n "$DEPS" ]; then
		ssh_cmd "opkg install --force-depends $DEPS" >/dev/null
	fi
	info "Dependencies installed"

	step 'Installing curl and libcurl binaries'
	curl_ipk=$(find "$PKG_DIR" -name 'curl_*.ipk' | head -1)
	libcurl_ipk=$(find "$PKG_DIR" -name 'libcurl4_*.ipk' | head -1)
	[ -n "$curl_ipk" ] && [ -n "$libcurl_ipk" ] \
		|| fail 'curl/libcurl IPK not found in archive'

	mkdir -p "$TMP/extract/curl" "$TMP/extract/libcurl"
	tar -xzf "$curl_ipk" -C "$TMP/extract/curl"
	tar -xzf "$TMP/extract/curl/data.tar.gz" -C "$TMP/extract/curl"
	tar -xzf "$libcurl_ipk" -C "$TMP/extract/libcurl"
	tar -xzf "$TMP/extract/libcurl/data.tar.gz" -C "$TMP/extract/libcurl"

	ssh_cmd 'cp /usr/bin/curl /usr/bin/curl.bak-http3 2>/dev/null || true'
	copy_to_router "$TMP/extract/curl/usr/bin/curl" '/usr/bin/curl'
	copy_to_router "$TMP/extract/libcurl/usr/lib/libcurl.so.4.8.0" '/usr/lib/libcurl.so.4.8.0'
	ssh_cmd 'chmod 755 /usr/bin/curl; chmod 644 /usr/lib/libcurl.so.4.8.0; \
		[ -e /usr/lib/libcurl.so.4 ] || ln -s libcurl.so.4.8.0 /usr/lib/libcurl.so.4'
fi

step 'Verifying HTTP/3 support'
info 'curl version on router:'
ssh_cmd 'curl -V | head -3'
if ssh_cmd 'curl -V | grep -q ngtcp2'; then
	line '='
	printf '%b\n' "${GREEN}  DONE: curl with HTTP/3 (QUIC) is installed${NC}"
	line '='
else
	fail 'ngtcp2 not found in curl -V'
fi
