#!/usr/bin/env bash
# 用仓库 Secrets 里的同一把钥匙重新签名，保证手机版和电视版每次都能覆盖安装。
# 没有设置钥匙时跳过（这时打出的包不能覆盖旧版）。
set -euo pipefail
APK="$1"
KS="${RUNNER_TEMP:-/tmp}/iptv.jks"
if [ ! -f "$KS" ]; then
  echo "::warning::No signing key; $APK keeps Gradle's signature."
  exit 0
fi
SIGNER=$(ls -d "$ANDROID_HOME"/build-tools/*/ | sort -V | tail -1)apksigner
"$SIGNER" sign --ks "$KS" --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android "$APK"
"$SIGNER" verify --print-certs "$APK" | grep -i "SHA-256"
