#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Integrate the repository-pinned OpenClash Neo APK into the ZN M2 image.

set -euo pipefail

if [[ "$WRT_CONFIG" != "IPQ60XX-WIFI-NO" ]]; then
  echo "OpenClash Neo integration skipped for WRT_CONFIG=$WRT_CONFIG"
  exit 0
fi

APK_PATH="$GITHUB_WORKSPACE/Packages/OpenClash-Neo/openclash-neo-0.48.2.6-arm64.apk"
ROOTFS_MK="$GITHUB_WORKSPACE/wrt/include/rootfs.mk"
EXPECTED_GIT_BLOB="cc8c32bda682393e4c08e1d443137795c56d9893"

[[ -s "$APK_PATH" ]] || {
  echo "ERROR: OpenClash Neo ARM64 APK is missing: $APK_PATH"
  exit 1
}

ACTUAL_GIT_BLOB="$(git -C "$GITHUB_WORKSPACE" hash-object "$APK_PATH")"
[[ "$ACTUAL_GIT_BLOB" == "$EXPECTED_GIT_BLOB" ]] || {
  echo "ERROR: OpenClash Neo APK does not match the pinned repository blob."
  echo "Expected: $EXPECTED_GIT_BLOB"
  echo "Actual:   $ACTUAL_GIT_BLOB"
  exit 1
}

echo "OpenClash Neo APK SHA-256:"
sha256sum "$APK_PATH"

[[ -f "$ROOTFS_MK" ]] || {
  echo "ERROR: ImmortalWrt include/rootfs.mk not found: $ROOTFS_MK"
  exit 1
}

python3 - "$ROOTFS_MK" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text()
marker = "WRT-OPENCLASH-NEO-APK-INSTALL"

if marker in source:
    print("OpenClash Neo rootfs hook already exists.")
    raise SystemExit(0)

anchor = "\t@mkdir -p $(1)/var/lock\n"
if source.count(anchor) != 1:
    raise SystemExit(
        "ERROR: expected rootfs.mk insertion point exactly once; "
        f"found {source.count(anchor)}"
    )

block = anchor + """\t@# WRT-OPENCLASH-NEO-APK-INSTALL
\t@if [ -z "$(CONFIG_USE_APK)" ]; then \\
\t\techo "ERROR: OpenClash Neo integration requires an APK-based rootfs."; exit 1; \\
\tfi; \\
\tAPK_PATH="$(GITHUB_WORKSPACE)/Packages/OpenClash-Neo/openclash-neo-0.48.2.6-arm64.apk"; \\
\ttest -s "$$APK_PATH" || { echo "ERROR: OpenClash Neo APK missing: $$APK_PATH"; exit 1; }; \\
\techo "Installing repository-pinned OpenClash Neo into rootfs $(1)..."; \\
\t$(call apk,$(1)) --no-scripts --repositories-file /dev/null \\
\t\t--repository file://$(PACKAGE_DIR_ALL)/packages.adb \\
\t\t--allow-untrusted add "$$APK_PATH"
"""

path.write_text(source.replace(anchor, block, 1))
print("Patched include/rootfs.mk with the OpenClash Neo APK rootfs hook.")
PY
