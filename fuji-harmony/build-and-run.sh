#!/bin/bash
# 构建 → 安装 → 启动
# 前提：在 DevEco Studio 里配好签名（File → Project Structure → Signing Configs）
set -e

DEVECO="/Applications/DevEco-Studio.app/Contents"
export DEVECO_SDK_HOME="$DEVECO/sdk"
export JAVA_HOME="$DEVECO/jbr/Contents/Home"
export PATH="$JAVA_HOME/bin:$DEVECO/tools/node/bin:$PATH"
HVIGOR="$DEVECO/tools/hvigor/bin/hvigorw"
HDC="$DEVECO/sdk/default/openharmony/toolchains/hdc"
BUNDLE="com.jibin.fujitransfer"
ABILITY="EntryAbility"

cd "$(dirname "$0")"

echo "==> 检查设备"
TARGETS=$("$HDC" list targets 2>/dev/null | tr -d '\r')
if [ -z "$TARGETS" ] || [ "$TARGETS" = "[Empty]" ]; then
  echo "没有检测到设备。确认：手机开开发者模式 + USB 调试，用数据线连接。"
  exit 1
fi
echo "    设备: $TARGETS"

echo "==> 构建"
"$HVIGOR" assembleHap --mode module -p product=default -p buildMode=debug --no-daemon

HAP=$(find entry/build -name "*.hap" ! -name "*unsigned*" 2>/dev/null | head -1)
if [ -z "$HAP" ]; then
  echo
  echo "只生成了未签名的包，装不上。签名还没配："
  echo "  1. DevEco Studio 打开本工程"
  echo "  2. File → Project Structure → Signing Configs"
  echo "  3. 勾选 Automatically generate signature（需要登录华为账号）"
  echo "  4. 等它生成完，再跑一次本脚本"
  exit 1
fi

echo "==> 安装 $HAP"
"$HDC" install -r "$HAP"

echo "==> 启动"
"$HDC" shell aa start -a "$ABILITY" -b "$BUNDLE" || true

echo "==> 完成。看日志："
echo "    $HDC hilog | grep FujiTransfer"
