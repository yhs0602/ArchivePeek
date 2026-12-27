#!/bin/zsh
# 사용법: ./build.sh          빌드만
#         ./build.sh install  빌드 후 ~/Applications에 설치하고 확장 등록
#         SIGN_IDENTITY=- ./build.sh  인증서 없이 임시 서명
# 필요: Xcode, brew install zstd lz4 (정적 링크라 실행할 때는 필요 없음)
set -euo pipefail
cd "${0:A:h}"
BREW=${HOMEBREW_PREFIX:-/opt/homebrew}
APP=build/ArchivePeek.app
EXT=$APP/Contents/PlugIns/ArchivePeekQuickLook.appex
TARGET=$(uname -m)-apple-macosx26.0

rm -rf build
mkdir -p $APP/Contents/MacOS $EXT/Contents/MacOS build/obj
python3 make_plists.py $APP/Contents/Info.plist $EXT/Contents/Info.plist

clang -target $TARGET -O2 -Wall -Wextra -I$BREW/opt/zstd/include -I$BREW/opt/lz4/include \
  -c Sources/Core/arc.c -o build/obj/arc.o
common=(-target $TARGET -O -swift-version 5 -import-objc-header Sources/Core/arc.h Sources/Core/*.swift build/obj/arc.o
  $BREW/opt/zstd/lib/libzstd.a $BREW/opt/lz4/lib/liblz4.a -larchive)
swiftc $common Sources/App/main.swift -module-name ArchivePeek -o $APP/Contents/MacOS/ArchivePeek &
app_pid=$!
swiftc $common Sources/Extension/*.swift -parse-as-library -module-name ArchivePeekQuickLook -application-extension \
  -framework QuickLookUI -Xlinker -e -Xlinker _NSExtensionMain -o $EXT/Contents/MacOS/ArchivePeekQuickLook &
ext_pid=$!
wait $app_pid
wait $ext_pid

IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')}
codesign -f -s ${IDENTITY:--} -o runtime --timestamp=none --entitlements Extension.entitlements $EXT
codesign -f -s ${IDENTITY:--} -o runtime --timestamp=none $APP
codesign --verify --deep --strict $APP
echo "빌드 완료: $PWD/$APP"

if [[ ${1:-} == install ]]; then
  DEST=~/Applications/ArchivePeek.app
  mkdir -p ~/Applications
  rm -rf $DEST
  ditto $APP $DEST
  ./register.sh $DEST
fi
