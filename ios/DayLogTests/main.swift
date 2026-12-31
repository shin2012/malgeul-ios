import Foundation

// 하루 기록 순수 로직 시험 (리눅스 swiftc): bash ios/DayLogTests/run.sh
var failures = 0
func check(_ cond: Bool, _ msg: String, line: Int = #line) {
    if cond { print("ok   \(msg)") } else { print("FAIL \(msg) (line \(line))"); failures += 1 }
}

var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
func d(_ s: String) -> Date {   // "2027-01-04 08:30" (월요일)
    let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm"; return f.date(from: s)!
}

// 일정
let std = DaySchedule.standard
check(std.isActive(at: d("2027-01-04 08:00"), calendar: cal), "월 08:00 녹음 시간")
check(!std.isActive(at: d("2027-01-04 07:59"), calendar: cal), "월 07:59 아님")
check(!std.isActive(at: d("2027-01-04 20:00"), calendar: cal), "월 20:00 끝")
check(!std.isActive(at: d("2027-01-02 10:00"), calendar: cal), "토요일 아님")
check(std.currentEnd(at: d("2027-01-04 12:00"), calendar: cal) == d("2027-01-04 20:00"), "현재 구간 끝 20:00")
check(std.nextStart(after: d("2027-01-04 21:00"), calendar: cal) == d("2027-01-05 08:00"), "다음 시작 화 08:00")
check(std.nextStart(after: d("2027-01-08 21:00"), calendar: cal) == d("2027-01-11 08:00"), "금 밤 → 다음 시작 월 08:00")
let night = DaySchedule(days: [6: [DayWindow.hm(22, 0, 2, 0)]])   // 금 22~02
check(night.isActive(at: d("2027-01-09 01:00"), calendar: cal), "자정 넘는 구간 (토 01:00)")
check(!night.isActive(at: d("2027-01-09 02:00"), calendar: cal), "자정 넘는 구간 끝")
check(DayWindow.hm(8, 0, 20, 0).label == "08:00~20:00", "구간 표시")

// 조건
let g = GateSettings()
check(g.decide(.init(charging: true, battery: 0.1, lowPower: false, hot: false)) == .allowed, "충전 중 → 처리")
check(!g.decide(.init(charging: false, battery: 0.9, lowPower: false, hot: false)).allowed, "기본은 충전 안 하면 대기")
check(!g.decide(.init(charging: true, battery: 0.9, lowPower: false, hot: true)).allowed, "뜨거우면 대기")
var g2 = GateSettings(); g2.condition = .chargingOrBattery
check(g2.decide(.init(charging: false, battery: 0.5, lowPower: false, hot: false)) == .allowed, "배터리 50% → 처리")
check(!g2.decide(.init(charging: false, battery: 0.3, lowPower: false, hot: false)).allowed, "배터리 30% → 대기")
check(!g2.decide(.init(charging: false, battery: 0.9, lowPower: true, hot: false)).allowed, "저전력 → 대기")

// 센서
let ss = SensorSettings()
let base = SensorSnapshot(now: d("2027-01-04 10:00"), charging: false, stillSince: nil, automotive: false,
                          lastSpeech: d("2027-01-04 09:59"), inCall: false, meetingRecording: false)
check(SensorPolicy.evaluate(base, settings: ss, calendar: cal) == .record, "평소 → 녹음")
var s = base; s.meetingRecording = true; s.inCall = true
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .pause(.meeting), "회의 녹음이 최우선")
s = base; s.inCall = true
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .pause(.call), "통화")
s = base; s.automotive = true; s.lastSpeech = d("2027-01-04 09:58")
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .pause(.driving), "운전 + 2분 조용 → 쉬기")
s.lastSpeech = s.now
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .record, "운전 중 말소리 → 녹음")
s = base; s.lastSpeech = d("2027-01-04 09:39")
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .pause(.quiet), "21분 조용 → 쉬기")
s = base; s.now = d("2027-01-05 01:00"); s.charging = true; s.stillSince = d("2027-01-05 00:20"); s.lastSpeech = s.now
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .pause(.sleep), "새벽 충전 + 40분 정지 → 잠")
s.stillSince = d("2027-01-05 00:50")
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .record, "정지 10분이면 아직 녹음")
s.stillSince = d("2027-01-05 00:20"); s.charging = false
check(SensorPolicy.evaluate(s, settings: ss, calendar: cal) == .record, "충전 안 하면 잠 아님")
var off = ss; off.quiet = false
s = base; s.lastSpeech = d("2027-01-04 08:00")
check(SensorPolicy.evaluate(s, settings: off, calendar: cal) == .record, "조용함 끄면 계속 녹음")

// 말소리 감지
var det = SpeechDetector()
for _ in 0..<100 { _ = det.feed(-60) }                 // 10초 조용
check(!det.speaking, "조용하면 말소리 아님")
var hit = false
for _ in 0..<20 { if det.feed(-30) { hit = true } }    // 2초 큰 소리
check(hit, "2초 큰 소리 → 말소리")
for _ in 0..<30 { _ = det.feed(-60) }
check(!det.speaking, "다시 조용 → 해제")
var det2 = SpeechDetector()
var blip = false
for i in 0..<100 { if det2.feed(i % 10 == 0 ? -25 : -60) { blip = true } }
check(!blip, "짧은 툭 소리는 말소리 아님")

// 보관
let now = d("2027-01-10 12:00")
let items = [
    RetentionItem(id: "a", processedAt: d("2027-01-06 12:00"), bytes: 100, highlighted: false, startedAt: d("2027-01-06 09:00")),
    RetentionItem(id: "b", processedAt: d("2027-01-09 12:00"), bytes: 100, highlighted: false, startedAt: d("2027-01-09 09:00")),
    RetentionItem(id: "c", processedAt: d("2027-01-01 12:00"), bytes: 100, highlighted: true, startedAt: d("2027-01-01 09:00")),
    RetentionItem(id: "p", processedAt: nil, bytes: 100, highlighted: false, startedAt: d("2026-12-01 09:00")),
]
var rs = RetentionSettings()
check(RetentionPolicy.plan(items, settings: rs, now: now).delete == ["a"], "3일 지난 처리 조각만 삭제, 중요·처리 전은 유지")
rs.audioDays = 0
check(RetentionPolicy.plan(items, settings: rs, now: now).delete == ["a", "b"], "처리 후 바로 삭제")
rs.audioDays = nil
check(RetentionPolicy.plan(items, settings: rs, now: now).delete.isEmpty, "계속 보관")
rs.capBytes = 250
let capped = RetentionPolicy.plan(items, settings: rs, now: now)
check(capped.delete == ["a", "b"], "상한 넘으면 처리 끝난 오래된 것부터 (중요는 나중)")
rs.capBytes = 50
let over = RetentionPolicy.plan(items, settings: rs, now: now)
check(over.overCapUnprocessed && !over.delete.contains("p"), "처리 전 조각은 상한 넘어도 안 지우고 경고")

print(failures == 0 ? "PASS 하루 기록 로직" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
