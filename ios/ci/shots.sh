#!/bin/bash
# Usage: shots.sh <app path> <out dir>
set -u
APP="$1"; OUT="$2"; mkdir -p "$OUT"
BUNDLE=kr.b-612.malgeul
ARGS=(-demoServer http://127.0.0.1:8080 -demoToken demo)
DEFAULT="list detail chat doc record settings"
read -r -a SCREENS <<< "${SCREENS:-$DEFAULT}"

pick() { xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
c=[x for k,v in d.items() if 'iOS' in k for x in v if x['name'].startswith('$1')]
c.sort(key=lambda x: x['name'])
print(c[-1]['udid'] if c else '')"; }

# 실제 라이브 액티비티: 앱이 띄움 → 설정 앱으로 넘어가 다이내믹 아일랜드 → 잠금(⌘L) 후 깨워(⌘⇧H) 잠금 화면
real_live() {
  local UDID=$1 NAME=$2 s=$3
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" "${ARGS[@]}" -screen "$s" >/dev/null
  sleep 12
  xcrun simctl io "$UDID" screenshot "$OUT/${NAME}-${s}-app.png" >/dev/null 2>&1
  xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null 2>&1 || true
  sleep 4
  xcrun simctl io "$UDID" screenshot "$OUT/${NAME}-${s}-island.png" >/dev/null 2>&1 && echo "shot $NAME $s island"
  open -a Simulator --args -CurrentDeviceUDID "$UDID" || true
  sleep 6
  osascript -e 'tell application "Simulator" to activate' -e 'delay 1' \
    -e 'tell application "System Events" to keystroke "l" using command down' || echo "lock keystroke failed"
  # 암호 없는 시뮬레이터는 홈 버튼을 누르면 바로 잠금이 풀리므로 잠근 직후 화면을 찍음
  sleep 2
  xcrun simctl io "$UDID" screenshot "$OUT/${NAME}-${s}-lock.png" >/dev/null 2>&1 && echo "shot $NAME $s lock"
  sleep 4
  xcrun simctl io "$UDID" screenshot "$OUT/${NAME}-${s}-lock2.png" >/dev/null 2>&1 && echo "shot $NAME $s lock2"
  osascript -e 'tell application "Simulator" to quit' || true
  sleep 2
}

for kind in "iPhone" "iPad Pro"; do
  UDID=$(pick "$kind")
  [ -z "$UDID" ] && { echo "no $kind"; continue; }
  NAME=$(echo "$kind" | tr ' ' '_')
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b
  xcrun simctl status_bar "$UDID" override --time 9:41 --batteryLevel 100 --cellularBars 4 || true
  if [ "$kind" = "iPad Pro" ]; then xcrun simctl ui "$UDID" appearance dark || true; fi
  xcrun simctl install "$UDID" "$APP"
  # 실제 기기 녹음 색인 경로에 중립적인 미업로드 예시를 넣는다.
  DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
  python3 - "$DATA" <<'PY'
import pathlib, sys, wave
root = pathlib.Path(sys.argv[1])
folder = root / 'Documents' / '녹음'
folder.mkdir(parents=True, exist_ok=True)
for name, seconds in [('서비스 운영 점검 녹음', 8), ('외부에서 가져온 제목이 아주 긴 회의 녹음 예시 파일', 2), ('짧은 메모', 1)]:
    with wave.open(str(folder / (name + '.wav')), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
        w.writeframes(b'\0\0' * 16000 * seconds)
PY
  # tinyasr 점검: 맥 음성 합성으로 한국어 문장을 만들어 앱 Documents에 넣음
  if [[ " ${SCREENS[*]} " == *" asrtest "* ]]; then
    say -v '?' | grep -i ko_KR || true
    V=$(say -v '?' | grep ko_KR | head -1 | sed -E 's/ +ko_KR.*//')
    echo "voice: ${V:-없음}"
    say ${V:+-v "$V"} -o /tmp/asrtest.aiff "안녕하세요. 오늘 회의는 오후 세 시에 시작합니다. 김민수 씨가 예산표를 금요일까지 정리하기로 했습니다."
    afconvert -f m4af -d aac -c 1 /tmp/asrtest.aiff "$DATA/Documents/asrtest.m4a" && ls -la "$DATA/Documents/asrtest.m4a" && afinfo "$DATA/Documents/asrtest.m4a" | grep -i duration
  fi
  first=1
  for s in "${SCREENS[@]}"; do
    # 잠금 화면 점검(live·real): 이름 끝이 dark면 다크 모드, 아니면 주간 모드
    case "$s" in
      live|real) xcrun simctl ui "$UDID" appearance light || true ;;
      livedark|realdark) xcrun simctl ui "$UDID" appearance dark || true ;;
    esac
    if [ "$s" = real ] || [ "$s" = realdark ]; then
      real_live "$UDID" "$NAME" "$s"; first=0; continue
    fi
    xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" "${ARGS[@]}" -screen "$s" >/dev/null
    if [ $first = 1 ]; then sleep 15; first=0; else sleep 7; fi
    [ "$s" = uploadtest ] && sleep 30
    if [ "$s" = asrtest ]; then
      for i in $(seq 1 40); do grep -q '^done' "$DATA/Documents/asrtest.txt" 2>/dev/null && break; sleep 5; done
      echo "----- asrtest ($NAME)"; cat "$DATA/Documents/asrtest.txt" 2>/dev/null || echo "결과 없음"
    fi
    xcrun simctl io "$UDID" screenshot "$OUT/${NAME}-${s}.png" >/dev/null 2>&1 && echo "shot $NAME $s"
    if xcrun simctl spawn "$UDID" launchctl list | grep -q "$BUNDLE"; then echo "alive $NAME $s"; else echo "CRASHED $NAME $s"; fi
  done
  xcrun simctl shutdown "$UDID" || true
done
