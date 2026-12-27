#!/bin/zsh
# 사용법: register.sh [ArchivePeek.app 경로]
# Quick Look 확장을 macOS에 등록하고 켠다.
set -euo pipefail
APP=${1:-~/Applications/ArchivePeek.app}
APP=${APP:A}
EXT=$APP/Contents/PlugIns/ArchivePeekQuickLook.appex
ID=io.github.yhs0602.ArchivePeek.QuickLook
[[ -d $EXT ]] || { echo "확장을 찾을 수 없음: $EXT" >&2; exit 1; }

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R $APP
# LaunchServices 등록이 끝나기 전에는 추가가 무시될 수 있어 확인될 때까지 반복한다
for _ in {1..10}; do
  /usr/bin/pluginkit -a $EXT
  /usr/bin/pluginkit -e use -i $ID
  sleep 0.5
  if [[ "$(/usr/bin/pluginkit -m -v -i $ID 2>/dev/null)" == *$EXT* ]]; then
    /usr/bin/qlmanage -r >/dev/null 2>&1 || true
    echo "등록 완료: $APP"
    exit 0
  fi
done
echo "등록을 확인하지 못했습니다. 시스템 설정 > 일반 > 로그인 항목 및 확장 프로그램 > 훑어보기에서 ArchivePeek을 켜 주세요." >&2
exit 1
