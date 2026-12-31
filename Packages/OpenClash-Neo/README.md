# OpenClash Neo packages

Place the ZN M2-compatible OpenClash Neo installation package in this directory.

Expected package:
- Format: APK
- Architecture: ARM64 / aarch64
- Device target: ZN M2 (Qualcomm IPQ60xx / aarch64_cortex-a53)

Keep package versions in the filename, for example:
`luci-app-openclash_neo_<version>_aarch64_cortex-a53.apk`

Do not upload subscription URLs, proxy credentials, private YAML configurations, or other secrets to this public repository.

After uploading, record the exact package filename and SHA-256 in the build workflow before using it in firmware builds.
