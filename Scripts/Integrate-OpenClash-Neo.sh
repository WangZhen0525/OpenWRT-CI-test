#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Build the dependencies of the repository-pinned Neo APK and install it
# before root.orig is copied, so per-device rootfs and manifests include Neo.
set -euo pipefail

if [[ "${WRT_CONFIG:-}" != "IPQ60XX-WIFI-NO" ]]; then
  echo "OpenClash Neo integration skipped for WRT_CONFIG=${WRT_CONFIG:-}"
  exit 0
fi

WRT_ROOT="$GITHUB_WORKSPACE/wrt"
APK_PATH="$GITHUB_WORKSPACE/Packages/OpenClash-Neo/openclash-neo-0.48.2.6-arm64.apk"
EXPECTED_GIT_BLOB="cc8c32bda682393e4c08e1d443137795c56d9893"
NEO_DEPS=(bash flock libffi ruby ruby-base64 ruby-digest ruby-fileutils ruby-gems ruby-json ruby-open3 ruby-openssl ruby-securerandom ruby-socket ruby-tempfile ruby-timeout ruby-uri ruby-yaml ruby-zlib unzip)

case "${1:-prepare}" in
  select)
    # Apply after the user's config fragments, before make defconfig.
    for pkg in "${NEO_DEPS[@]}" luci-app-openclash; do
      sed -i -e "/^CONFIG_PACKAGE_${pkg}=/d" -e "/^# CONFIG_PACKAGE_${pkg} is not set$/d" "$WRT_ROOT/.config"
    done
    for pkg in "${NEO_DEPS[@]}"; do
      printf 'CONFIG_PACKAGE_%s=y\n' "$pkg" >> "$WRT_ROOT/.config"
    done
    printf '# CONFIG_PACKAGE_luci-app-openclash is not set\n' >> "$WRT_ROOT/.config"
    exit 0
    ;;
  verify)
    config="$WRT_ROOT/.config"
    grep -qx 'CONFIG_USE_APK=y' "$config" || { echo "ERROR: Neo requires APK-based rootfs."; exit 1; }
    missing=()
    for pkg in "${NEO_DEPS[@]}"; do
      grep -Fxq "CONFIG_PACKAGE_$pkg=y" "$config" || missing+=("$pkg")
    done
    if (( ${#missing[@]} )); then
      echo "ERROR: Neo dependencies missing after defconfig: ${missing[*]}"
      exit 1
    fi
    if grep -Eq '^CONFIG_PACKAGE_luci-app-openclash=[ym]$' "$config"; then
      echo "ERROR: Standard OpenClash must not be selected alongside pinned Neo."
      exit 1
    fi
    echo "Neo dependency preflight passed: ${NEO_DEPS[*]}"
    exit 0
    ;;
  prepare) ;;
  *) echo "ERROR: Unknown Neo integration mode: $1"; exit 2 ;;
esac

[[ -s "$APK_PATH" ]] || { echo "ERROR: Neo APK missing: $APK_PATH"; exit 1; }
ACTUAL_GIT_BLOB="$(git -C "$GITHUB_WORKSPACE" hash-object "$APK_PATH")"
[[ "$ACTUAL_GIT_BLOB" == "$EXPECTED_GIT_BLOB" ]] || {
  echo "ERROR: Neo APK does not match the pinned repository blob."
  exit 1
}
sha256sum "$APK_PATH"

# VIKINGYFY's source lacked libffi in the failed build, while the existing
# ImmortalWrt Ruby feed declares it. Restore only that core recipe if absent.
# This upstream commit removes the old patches; its source hash is in the recipe.
if [[ ! -f "$WRT_ROOT/package/libs/libffi/Makefile" && ! -f "$WRT_ROOT/package/feeds/packages/libffi/Makefile" ]]; then
  LIBFFI_REF="59d04cd0edc15baf61555df084aaf398c53cf45c"
  LIBFFI_BLOB="0153bd012f59406ed214f8d2007e36a183f8557c"
  recipe="$(mktemp)"
  trap 'rm -f "$recipe"' EXIT
  curl --fail --silent --show-error --location --retry 3 \
    "https://raw.githubusercontent.com/immortalwrt/immortalwrt/$LIBFFI_REF/package/libs/libffi/Makefile" \
    -o "$recipe"
  [[ "$(git hash-object "$recipe")" == "$LIBFFI_BLOB" ]] || { echo "ERROR: libffi recipe hash mismatch."; exit 1; }
  install -D -m 0644 "$recipe" "$WRT_ROOT/package/libs/libffi/Makefile"
  rm -f "$recipe"
  trap - EXIT
  echo "Restored pinned upstream libffi recipe."
fi

PACKAGE_MK="$WRT_ROOT/package/Makefile"
[[ -f "$PACKAGE_MK" ]] || { echo "ERROR: OpenWrt package/Makefile missing."; exit 1; }

python3 - "$PACKAGE_MK" "$EXPECTED_GIT_BLOB" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text()
marker = "WRT-OPENCLASH-NEO-APK-INSTALL"
if marker in source:
    print("Neo install hook already exists.")
    raise SystemExit(0)

# Install into the base rootfs before root.orig is copied, not in
# prepare_rootfs (which runs after the copy used by Image/Manifest).
anchor = "\trm -rf $(TARGET_DIR)/run\n\t$(CP) $(TARGET_DIR) $(TARGET_DIR_ORIG)\n"
if source.count(anchor) != 1:
    raise SystemExit(f"ERROR: expected APK rootfs insertion point once; got {source.count(anchor)}")

# Only the pinned local APK is installed with allow-untrusted; dependencies
# were selected and installed by the normal build before this hook.
# The blob identifier also participates in OpenWrt's rootfs cache key.
block = (
    "\t@# WRT-OPENCLASH-NEO-APK-INSTALL " + sys.argv[2] + "\n"
    "\t@echo 'Installing repository-pinned OpenClash Neo into the base rootfs...'\n"
    "\t$(call apk,$(TARGET_DIR)) --no-scripts --repositories-file /dev/null "
    "--repository file://$(PACKAGE_DIR_ALL)/packages.adb --allow-untrusted add "
    "\"$(GITHUB_WORKSPACE)/Packages/OpenClash-Neo/openclash-neo-0.48.2.6-arm64.apk\"\n"
)
path.write_text(source.replace(anchor, block + anchor, 1))
print("Patched package/Makefile before root.orig copy.")
PY
