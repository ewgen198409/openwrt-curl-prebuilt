<h1 align="center">OpenWrt 24.10 / 25.12 CURL HTTP/3 prebuilt packages</h1>
<p align="center">
  <img width="200" src="https://curl.se/logo/curl-logo.svg" />
</p>
<p align="center">
  <b>build curl library with quictls + libngtcp2 + libnghttp3</b>
</p>

-----------

## Build matrix

CI builds the same curl/QUIC package set for two OpenWrt branches:

- `openwrt-24.10` — opkg packages (`.ipk`);
- `openwrt-25.12` — apk packages (`.apk`).

Package sources (`curl`, `ngtcp2`, `nghttp2`, `nghttp3`, `openssl`) are taken
from `openwrt-25.12` for **both** branches: OpenSSL 3.0.x from 24.10 has no
QUIC API, while OpenSSL 3.5.x provides QUIC API v2 required by curl.

Artifacts are named `curl-<version>-<tag>-<arch>.tar.gz`, so 24.10 and 25.12
do not overwrite each other in the release.

## Install

On a router (from your PC):

One-liner directly from GitHub (version, OpenWrt tag and architecture are
detected automatically):

On the router itself, one command (architecture, OpenWrt version and release version are detected automatically):

```sh
wget -O /tmp/curl-h3-install.sh https://raw.githubusercontent.com/ewgen198409/openwrt-curl-prebuilt/main/scripts/install.sh && sh /tmp/curl-h3-install.sh
```

The same via `curl`:

```sh
curl -fsSL -o /tmp/curl-h3-install.sh https://raw.githubusercontent.com/ewgen198409/openwrt-curl-prebuilt/main/scripts/install.sh && sh /tmp/curl-h3-install.sh
```

With explicit overrides:

```sh
sh /tmp/curl-h3-install.sh 8.23.0 openwrt-24.10 x86_64
```

The script downloads the release archive, installs the dependency packages
and verifies `curl -V` contains `ngtcp2`. For opkg it also copies the freshly
built `curl` and `libcurl.so.4.8.0` directly, because opkg otherwise resolves
the official package of the same version without HTTP/3. The previous
`/usr/bin/curl` is kept as `/usr/bin/curl.bak-http3`.

## package source

- **curl:** [https://github.com/openwrt/packages](https://github.com/openwrt/packages/tree/openwrt-24.10/net/curl)
- **openssl:** [https://github.com/openwrt/openwrt](https://github.com/openwrt/openwrt/tree/openwrt-24.10/package/libs/openssl)
  
  **quictls patch:** [https://github.com/sbwml/r4s_build_script](https://github.com/sbwml/r4s_build_script/tree/master/openwrt/patch/openssl/quic)
  
- **ngtcp2:** https://github.com/sbwml/package_libs_ngtcp2
- **nghttp3:** https://github.com/sbwml/package_libs_nghttp3

## curl configuration

```py
CONFIG_LIBCURL_COOKIES=y
CONFIG_LIBCURL_FILE=y
CONFIG_LIBCURL_FTP=y
CONFIG_LIBCURL_HTTP=y
CONFIG_LIBCURL_NGHTTP2=y
CONFIG_LIBCURL_NGHTTP3=y
CONFIG_LIBCURL_NGTCP2=y
CONFIG_LIBCURL_NO_SMB="!"
CONFIG_LIBCURL_OPENSSL=y
CONFIG_LIBCURL_PROXY=y
CONFIG_LIBCURL_UNIX_SOCKETS=y
# CONFIG_LIBCURL_CRYPTO_AUTH is not set
# CONFIG_LIBCURL_DICT is not set
# CONFIG_LIBCURL_GNUTLS is not set
# CONFIG_LIBCURL_GOPHER is not set
# CONFIG_LIBCURL_IMAP is not set
# CONFIG_LIBCURL_LDAP is not set
# CONFIG_LIBCURL_LIBCURL_OPTION is not set
# CONFIG_LIBCURL_LIBIDN2 is not set
# CONFIG_LIBCURL_MBEDTLS is not set
# CONFIG_LIBCURL_NOSSL is not set
# CONFIG_LIBCURL_POP3 is not set
# CONFIG_LIBCURL_RTSP is not set
# CONFIG_LIBCURL_SMTP is not set
# CONFIG_LIBCURL_SSH2 is not set
# CONFIG_LIBCURL_TELNET is not set
# CONFIG_LIBCURL_TFTP is not set
# CONFIG_LIBCURL_THREADED_RESOLVER is not set
# CONFIG_LIBCURL_TLS_SRP is not set
# CONFIG_LIBCURL_VERBOSE is not set
# CONFIG_LIBCURL_WOLFSSL is not set
# CONFIG_LIBCURL_ZLIB is not set
# CONFIG_LIBCURL_ZSTD is not set
```
