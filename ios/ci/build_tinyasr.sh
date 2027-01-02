#!/usr/bin/env bash
# tinyasr → CTinyASR.xcframework(.zip). 사용: build_tinyasr.sh <커밋> <출력 폴더>  (macOS + rustup)
set -euo pipefail
REF=$1; OUT=$2
mkdir -p "$OUT"; cd "$OUT"
rm -rf tinyasr && git clone -q --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr.git
cd tinyasr
git sparse-checkout set --no-cone '/*' '!/models/' '!/web/'
git checkout -q "$REF"
export IPHONEOS_DEPLOYMENT_TARGET=18.0 MACOSX_DEPLOYMENT_TARGET=14.0
for t in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios aarch64-apple-darwin x86_64-apple-darwin; do
  cargo build --release --features c-api --target "$t"
done
L=target; mkdir -p fat/sim fat/mac hdr
lipo -create $L/aarch64-apple-ios-sim/release/libtinyasr.a $L/x86_64-apple-ios/release/libtinyasr.a -output fat/sim/libtinyasr.a
lipo -create $L/aarch64-apple-darwin/release/libtinyasr.a $L/x86_64-apple-darwin/release/libtinyasr.a -output fat/mac/libtinyasr.a
cp include/tinyasr.h hdr/
cat > hdr/module.modulemap <<'EOF'
module CTinyASR {
    header "tinyasr.h"
    export *
}
EOF
rm -rf "$OUT/CTinyASR.xcframework"
xcodebuild -create-xcframework \
  -library $L/aarch64-apple-ios/release/libtinyasr.a -headers hdr \
  -library fat/sim/libtinyasr.a -headers hdr \
  -library fat/mac/libtinyasr.a -headers hdr \
  -output "$OUT/CTinyASR.xcframework"
cp LICENSE "$OUT/CTinyASR.xcframework/LICENSE-tinyasr"
cd "$OUT" && rm -f CTinyASR.xcframework.zip && zip -qry CTinyASR.xcframework.zip CTinyASR.xcframework
ls -la "$OUT"
