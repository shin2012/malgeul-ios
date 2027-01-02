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

// 대본 (2단계)
let cs = d("2027-01-04 10:00"), ce = d("2027-01-04 10:30")
let mr = DayTranscriptLogic.mediaRanges(marks: [(d("2027-01-04 09:50"), true), (d("2027-01-04 10:05"), false),
                                                (d("2027-01-04 10:20"), true)], chunkStart: cs, chunkEnd: ce)
check(mr.count == 2 && mr[0] == (0, 300) && mr[1] == (1200, 1800), "영상 구간: 조각 전부터 켜짐 → 0~5분, 끝까지 켜짐 → 20~30분")
let ls = [DayLine(speaker: "Speaker A", text: "안녕", start: 10, end: 12),
          DayLine(speaker: "Speaker A", text: "회의 얘기", start: 400, end: 410),
          DayLine(speaker: "Speaker B", text: "드라마 대사", start: 1300, end: 1305)]
let dm = DayTranscriptLogic.dropMedia(ls, media: mr)
check(dm.kept.map(\.text) == ["회의 얘기"] && dm.dropped == 2, "영상·음악 구간 줄은 받아쓰기에서 뺌")

let me = [Float]([1, 0, 0, 0]), kim = [Float]([0, 1, 0, 0]), near = [Float]([0.95, 0.1, 0, 0])
var t = DayTranscript(chunkID: "c1", engine: "t", lines: [ls[0], DayLine(speaker: "Speaker B", text: "네 알겠습니다", start: 20, end: 22)],
                      embeddings: ["Speaker A": near, "Speaker B": kim], createdAt: cs)
check(t.display("Speaker B") == "화자 B", "이름 없으면 화자 B")
var people: [DayPerson] = []
(t, people) = DayTranscriptLogic.assign(t, label: "Speaker A", name: "나", isMe: true, people: people)
check(t.names["Speaker A"] == "나" && t.estimated.isEmpty && people.count == 1 && people[0].isMe, "이름 붙이기 → 사람 목록에 목소리 저장")
(t, people) = DayTranscriptLogic.assign(t, label: "Speaker B", name: "김OO", isMe: false, people: people)
let t2 = DayTranscript(chunkID: "c2", engine: "t", lines: [], embeddings: ["Speaker A": kim, "Speaker B": me, "Speaker C": [0.6, 0.6, 0.5, 0]], createdAt: ce)
let r2 = DayTranscriptLogic.refreshEstimates(t2, people: people)
check(r2.names["Speaker A"] == "김OO" && r2.names["Speaker B"] == "나" && r2.names["Speaker C"] == nil, "다른 조각에서 목소리로 자동 추정 (애매한 사람은 비워 둠)")
check(r2.display("Speaker A") == "김OO(추정)", "추정 이름 표시")
let twin = DayTranscript(chunkID: "c3", engine: "t", lines: [], embeddings: ["Speaker A": near, "Speaker B": [0.97, 0.05, 0, 0]], createdAt: ce)
let r3 = DayTranscriptLogic.refreshEstimates(twin, people: people)
check(r3.names.values.filter { $0 == "나" }.count == 1, "한 사람은 한 라벨에만")
var m3 = r2; m3.names["Speaker A"] = "박OO"; m3.estimated.removeAll { $0 == "Speaker A" }
let r4 = DayTranscriptLogic.refreshEstimates(m3, people: people)
check(r4.names["Speaker A"] == "박OO" && r4.names["Speaker B"] == "나", "사용자가 붙인 이름은 자동 추정이 덮지 않음")
let hits = DayTranscriptLogic.search("알겠 습니다", in: [t, r2])
check(hits.count == 1 && hits[0].chunkID == "c1" && hits[0].line == 1, "검색은 띄어쓰기 무시")
var pp = DayPerson(name: "x"); for _ in 0..<12 { pp.add([1, 0]) }
check(pp.samples.count == DayPerson.maxSamples, "목소리 샘플은 최근 8개까지")

// 요약 — 대화 나누기
let sc1 = d("2027-01-04 10:00"), sc2 = d("2027-01-04 10:30")
let st1 = DayTranscript(chunkID: "a", engine: "t", lines: [
    DayLine(speaker: "Speaker A", text: "예산 다시 보자", start: 10, end: 14),
    DayLine(speaker: "Speaker B", text: "네 금요일까지 정리할게요", start: 20, end: 24),
    DayLine(speaker: "Speaker A", text: "점심 뭐 먹지", start: 900, end: 903),        // 10:15 — 14분 뒤 → 새 대화
    DayLine(speaker: "Speaker B", text: "   ", start: 905, end: 906),
    DayLine(speaker: "Speaker B", text: "국수 어때", start: 1790, end: 1795)],      // 10:29:50 — 조각 끝
    names: ["Speaker A": "신요섭", "Speaker B": "김OO"], estimated: ["Speaker B"], createdAt: sc1)
let st2 = DayTranscript(chunkID: "b", engine: "t", lines: [
    DayLine(speaker: "Speaker A", text: "좋아 가자", start: 30, end: 33)], createdAt: sc2)   // 10:30:30 — 이어짐, 이름 없음
let skipT = DayTranscript(chunkID: "c", engine: "skip", lines: [], createdAt: sc2, skipped: "말소리 없음")
let convs = DaySummaryLogic.conversations(chunks: [(id: "b", startedAt: sc2), (id: "a", startedAt: sc1), (id: "c", startedAt: d("2027-01-04 11:00"))],
                                          transcripts: ["a": st1, "b": st2, "c": skipT], meNames: ["신요섭"], calendar: cal)
check(convs.count == 3, "5분 넘게 끊기면 새 대화 (\(convs.count))")
check(convs[0].id == "a#0" && convs[0].lines == ["10:00 나: 예산 다시 보자", "10:00 김OO: 네 금요일까지 정리할게요"], "나로 지정한 이름은 '나', 시각 붙은 줄")
check(convs[0].speakers == ["나", "김OO"], "화자 등장 순서")
check(convs[1].refs.count == 1, "빈 줄은 뺌")
check(convs[2].refs.map(\.chunkID) == ["a", "b"] && convs[2].lines.last == "10:30 화자 A(10:30): 좋아 가자", "조각을 넘는 대화, 이름 없는 화자는 조각 시각 표시")
check(convs[0].signature == DaySummaryLogic.conversations(chunks: [(id: "a", startedAt: sc1)], transcripts: ["a": st1], meNames: ["신요섭"], calendar: cal)[0].signature, "지문은 같은 대본이면 같음")

// 쪼개기
let packed = DaySummaryLogic.pack(["aaaa", "bbbb", "cccc", String(repeating: "x", count: 12)], maxChars: 10)
check(packed == [["aaaa", "bbbb"], ["cccc"], ["xxxxxxxxxx"], ["xx"]], "글자 수 한도로 묶고 긴 줄은 자름 \(packed)")
check(DaySummaryLogic.pack([], maxChars: 10).isEmpty, "빈 대본")

// 정리 → 저장
let draft = DayConvDraft(topic: " 예산 조정(豫算)", summary: ["- 예산을 다시 보기로 함", "", "김OO가 정리", "넷째", "다섯째"], decisions: ["금요일까지 정리"],
                         todos: [(text: "예산표 정리", due: "2027-01-08"), (text: " ", due: "")], appointments: [(title: "예산 회의", when: "2027-01-08 14:00", place: "")],
                         quote: "“금요일까지 할게요”")
var prevSum = DaySummaryLogic.summary(of: convs[0], draft: draft, previous: nil, now: sc1)
check(prevSum.topic == "예산 조정", "한자 제거: \(prevSum.topic)")
check(prevSum.summary == ["예산을 다시 보기로 함", "김OO가 정리", "넷째"], "요약 3줄, 빈 줄·글머리표 제거")
check(prevSum.todos.count == 1 && prevSum.todos[0].due == "2027-01-08", "빈 할 일은 뺌")
check(prevSum.quote == "금요일까지 할게요", "인용 따옴표 제거")
prevSum.todos[0].addedAt = sc2
let again = DaySummaryLogic.summary(of: convs[0], draft: draft, previous: prevSum, now: sc2)
check(again.todos[0].addedAt == sc2, "다시 요약해도 '추가함' 표시 유지")
check(DaySummaryLogic.title(prevSum, calendar: cal).hasPrefix("10:00 · 김OO · 예산 조정"), "제목: 시각 · 사람 · 주제")

// 할 일 판단
var dayS = DaySummaryDay(day: "2027-01-04", convs: [prevSum])
var w = DaySummaryLogic.work(convs, existing: dayS)
check(w.todo.map(\.id) == [convs[1].id, convs[2].id] && w.digestStale, "요약 없는 대화만 다시, 하루 요약은 새로")
var failedS = prevSum; failedS.id = convs[1].id; failedS.signature = convs[1].signature; failedS.failed = "안전 필터"
dayS.convs.append(failedS)
w = DaySummaryLogic.work(convs, existing: dayS)
check(w.todo.map(\.id) == [convs[2].id], "같은 대본에서 실패한 대화는 다시 시도 안 함")
dayS.digest = DayDigest(overview: "x", signature: DaySummaryLogic.digestSignature(convs), createdAt: sc2)
check(!DaySummaryLogic.work(convs, existing: dayS).digestStale, "대화가 그대로면 하루 요약 유지")
var sum2 = prevSum; sum2.id = "z"; sum2.todos = [DayTodo(id: "z#t0", text: "예산표  정리")]; sum2.speakers = ["나", "박OO", "화자 B"]
dayS.convs.append(sum2)
check(dayS.todos.count == 1 && dayS.people == ["김OO", "박OO"], "하루 할 일 중복 제거, 만난 사람은 이름 있는 사람만")

// 짧은 대화
check(DaySummaryLogic.spokenChars(convs[0]) == 17, "말한 글자 수(시각·이름 제외) \(DaySummaryLogic.spokenChars(convs[0]))")
let shortS = DaySummaryLogic.shortSummary(of: convs[0], now: sc1)
check(shortS.topic == DaySummaryLogic.shortTopic && shortS.summary == ["예산 다시 보자"], "짧은 대화는 모델 없이 첫 말만")
check(DaySummaryLogic.digestLines([shortS, prevSum], calendar: cal).count == 1, "하루 개요에는 짧은 대화 제외")

// 만들 때
var ssum = DaySummarySettings()
check(!DaySummaryLogic.shouldBuild(day: d("2027-01-04 00:00"), now: d("2027-01-04 21:59"), settings: ssum, calendar: cal), "오늘은 22시 전엔 안 만듦")
check(DaySummaryLogic.shouldBuild(day: d("2027-01-04 00:00"), now: d("2027-01-04 22:00"), settings: ssum, calendar: cal), "22시부터 만듦")
check(DaySummaryLogic.shouldBuild(day: d("2027-01-03 00:00"), now: d("2027-01-04 01:00"), settings: ssum, calendar: cal), "지난 날은 언제든")

// 알림
func plan(_ now: String, _ st: [String: DayNotifyState], _ s: DaySummarySettings = DaySummarySettings()) -> [DayNotifyAction] {
    DaySummaryLogic.notifyPlan(now: d(now), settings: s, calendar: cal) { st[$0] ?? DayNotifyState(hasData: false, ready: false, notified: false) }
}
let pend = DayNotifyState(hasData: true, ready: false, notified: false)
let rdy = DayNotifyState(hasData: true, ready: true, notified: false)
let done = DayNotifyState(hasData: true, ready: true, notified: true)
check(plan("2027-01-04 23:00", ["2027-01-04": pend]) == [.schedule(at: d("2027-01-05 07:00"), day: "2027-01-04", ready: false)], "밤: 다음 날 7시 '준비 중' 예약")
check(plan("2027-01-04 23:30", ["2027-01-04": rdy]) == [.schedule(at: d("2027-01-05 07:00"), day: "2027-01-04", ready: true)], "요약 끝나면 7시 '준비됨'으로 바꿔 예약")
check(plan("2027-01-05 09:00", ["2027-01-04": rdy]) == [.postNow(day: "2027-01-04"), .cancel], "7시 지나 늦게 끝나면 바로 알림")
check(plan("2027-01-05 09:00", ["2027-01-04": done]) == [.cancel], "이미 알린 날은 다시 안 알림")
check(plan("2027-01-04 23:00", [:]) == [.cancel], "기록 없는 날은 알림 없음")
var imm = DaySummarySettings(); imm.immediate = true
check(plan("2027-01-04 23:30", ["2027-01-04": rdy], imm) == [.postNow(day: "2027-01-04"), .cancel], "바로 알림")
var noNotify = DaySummarySettings(); noNotify.notify = false
check(plan("2027-01-04 23:30", ["2027-01-04": rdy], noNotify) == [.cancel], "알림 끔")
var evening = DaySummarySettings(); evening.notifyMinute = 23 * 60
check(DaySummaryLogic.key(DaySummaryLogic.reportDay(notifyAt: d("2027-01-04 23:00"), settings: evening, calendar: cal), calendar: cal) == "2027-01-04", "알림이 만들기보다 늦으면 그날 요약")

// 날짜 글자
check(DaySummaryLogic.parseWhen("2027-01-08 14:00", calendar: cal).map { $0.date == d("2027-01-08 14:00") && $0.hasTime } == true, "날짜+시각")
check(DaySummaryLogic.parseWhen("2027-01-08", calendar: cal)?.hasTime == false, "날짜만")
check(DaySummaryLogic.parseWhen("목요일 오후", calendar: cal) == nil && DaySummaryLogic.parseWhen("2027-02-30", calendar: cal) == nil, "형식 아님·없는 날")
check(DaySummaryLogic.dayContext(d("2027-01-04 00:00"), calendar: cal) == "2027년 1월 4일 월요일, 2027-01-04", "모델에 줄 날짜")
check(DaySummaryLogic.date(fromKey: "2027-01-04", calendar: cal) == d("2027-01-04 00:00"), "날 열쇠 ↔ 날짜")

// 설정 파일 호환 (새 칸이 없는 예전 파일)
let oldJSON = #"{"enabled":false,"notifyMinute":480}"#.data(using: .utf8)!
let decoded = try! JSONDecoder().decode(DaySummarySettings.self, from: oldJSON)
check(!decoded.enabled && decoded.notifyMinute == 480 && decoded.buildMinute == 1320 && decoded.notify, "예전 설정 파일도 읽음")

// tinyasr 변환
let gzHead: [UInt8] = [0x1f, 0x8b, 8, 0x08, 0, 0, 0, 0, 0, 3] + Array("ko.tzf".utf8) + [0] + [1, 2, 3, 4, 5] + [9, 9, 9, 9, 6, 0, 0, 0]
check(DayASRLogic.gzipPayload(gzHead) == 17..<22, "gzip 머리말(파일 이름 포함) 건너뜀")
check(DayASRLogic.gzipSize(gzHead) == 6, "gzip 원래 크기")
check(DayASRLogic.gzipPayload([0, 1, 2] + Array(repeating: 0, count: 20)) == nil, "gzip 아님")
let tw = DayASRLogic.timedWords([(text: "선", start: 1, end: 1.1, join: false), (text: "생", start: 1.1, end: 1.2, join: true),
                                 (text: "님", start: 1.2, end: 1.3, join: true), (text: "\n\n", start: 1.3, end: 1.3, join: true),
                                 (text: "안녕하세요.", start: 2, end: 1.9, join: false)])
check(tw.map(\.text) == [" 선", "생", "님", " 안녕하세요."] && tw[3].end == 2, "붙여 쓸 글자는 붙이고 문단 나눔은 뺌")
let segs = Aligner.align(words: tw, turns: [])
check(segs.count == 1 && segs[0].text == "선생님 안녕하세요.", "정렬기에 넣으면 띄어쓰기대로 한 줄: \(segs.map(\.text))")
check(DayASRLogic.context(names: ["나", "김OO", " 김OO", "박OO"]) == "김OO, 박OO", "인식 보정 낱말")
let oldDay = #"{"summary":{"enabled":true}}"#.data(using: .utf8)!
check(DayASRLogic.engineName.hasPrefix("tinyasr-ko-"), "엔진 이름")
_ = oldDay

print(failures == 0 ? "PASS 하루 기록 로직" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
