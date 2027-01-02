#if os(iOS)
import SwiftUI

/// '하루' 화면 — 회의 노트와 분리된 하루 종일 기록. 모든 데이터는 이 아이폰에만 있다.
struct DayLogView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var rec = DayRecorder.shared
    @StateObject private var store = DayLogStore.shared
    @StateObject private var queue = DayJobQueue.shared
    @StateObject private var sensors = DaySensors.shared
    @StateObject private var player = DayPlayer.shared
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var showSettings = false
    @State private var query = ""
    @State private var open: DayOpenTarget?
    @ObservedObject private var router = Router.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        searchResults
                    } else {
                        statusCard
                        queueCard
                        dayPicker
                        DaySummaryCard(day: day) { open = $0 }
                        timeline
                    }
                    Text("하루 기록은 이 아이폰에만 저장돼요. 서버·아이클라우드로 보내지 않아요.")
                        .font(.system(size: 12.5)).foregroundStyle(Color.mgFg3)
                        .frame(maxWidth: .infinity).padding(.top, 8)
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(Color.mgBg2)
            .navigationTitle("하루")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .barLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("닫기")
                }
                ToolbarItem(placement: .barTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("하루 기록 설정")
                }
            }
            .sheet(isPresented: $showSettings) { DayLogSettingsView() }
            .sheet(item: $open) { o in DayChunkDetailView(chunkID: o.chunkID, focusLine: o.line) }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "하루 기록 대본 검색")
            .task {
                #if DEBUG
                let args = ProcessInfo.processInfo.arguments
                if args.contains("daydetail") { open = DayOpenTarget(chunkID: "demo-1000.m4a", line: 1) }
                if args.contains("daysearch") { query = "자료" }
                if args.contains("daydemo") || args.contains("daydetail") || args.contains("daysearch") { return }
                #endif
                openRequestedDay()
                queue.start()
                await rec.reconcile(foreground: true)
            }
            .onChange(of: router.dayLogDay) { _, _ in openRequestedDay() }
            .alert("마이크 권한", isPresented: $rec.permissionDenied) {
                Button("확인", role: .cancel) {}
            } message: { Text("설정 > 말글에서 마이크를 허용해 주세요.") }
        }
    }

    /// 요약 알림을 눌러 들어오면 그 날을 보여 줌
    private func openRequestedDay() {
        guard let k = router.dayLogDay else { return }
        if let d = DaySummaryLogic.date(fromKey: k) { day = d; query = "" }
        router.dayLogDay = nil
    }

    // MARK: 상태

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(dotColor).frame(width: 10, height: 10)
                Text(statusTitle).font(.system(size: 19, weight: .bold)).foregroundStyle(Color.mgFg)
                Spacer()
                if rec.phase == .recording { LevelBar(level: rec.level) }
            }
            Text(statusDetail).font(.system(size: 14)).foregroundStyle(Color.mgFg2)
            if sensors.motionDenied {
                Text("움직임 권한이 꺼져 있어 잠·운전 자동 쉬기가 동작하지 않아요. 설정 > 말글 > 동작 및 피트니스.")
                    .font(.system(size: 12.5)).foregroundStyle(Color.mgDanger)
            }
            controls
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.mgLine, lineWidth: 1))
    }

    @ViewBuilder private var controls: some View {
        switch rec.phase {
        case .off, .failed:
            Button { Task { await rec.turnOn(now: true) } } label: {
                Label("하루 기록 켜기", systemImage: "record.circle").frame(maxWidth: .infinity)
            }.buttonStyle(WebButtonStyle(full: true))
        case .waiting:
            HStack {
                Button { Task { await rec.turnOn(now: true) } } label: { Text("지금부터 기록") }
                    .buttonStyle(WebButtonStyle(full: true))
                Button("끄기") { rec.turnOff() }.buttonStyle(WebButtonStyle(kind: .ghost))
            }
        case .recording, .resting:
            VStack(spacing: 8) {
                HStack {
                    if case .resting = rec.phase {
                        Button { rec.resumeNow() } label: { Label("다시 기록", systemImage: "record.circle") }
                            .buttonStyle(WebButtonStyle(full: true))
                    } else {
                        Menu {
                            Button("5분") { rec.pause(minutes: 5) }
                            Button("15분") { rec.pause(minutes: 15) }
                            Button("1시간") { rec.pause(minutes: 60) }
                            Button("이번 녹음 시간 끝까지") { rec.pause(minutes: nil) }
                        } label: {
                            Label("잠시 쉬기", systemImage: "pause.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(WebButtonStyle(kind: .ghost, full: true))
                    }
                    Button { rec.markHighlight() } label: { Label("중요 표시", systemImage: "star") }
                        .buttonStyle(WebButtonStyle(kind: .ghost))
                        .disabled(rec.phase != .recording)
                }
                Button("하루 기록 끄기") { rec.turnOff() }
                    .font(.system(size: 14)).foregroundStyle(Color.mgFg3)
            }
        }
    }

    private var dotColor: Color {
        switch rec.phase {
        case .recording: .mgDanger
        case .resting: .orange
        case .failed: .mgDanger
        default: .mgFg4
        }
    }

    private var statusTitle: String {
        switch rec.phase {
        case .off: "꺼져 있음"
        case .waiting: "녹음 시간을 기다리는 중"
        case .recording: "기록 중"
        case .resting(let r): "쉬는 중 · \(r.label)"
        case .failed: "멈춤"
        }
    }

    private var statusDetail: String {
        let today = Fmt.durationKo(Int(todayRecorded))
        switch rec.phase {
        case .off: return "켜면 정한 녹음 시간에 자동으로 기록해요. 30분마다 파일로 나눠 이 아이폰에 저장해요."
        case .waiting:
            if let n = store.settings.schedule.nextStart(after: .now) { return "\(Self.when(n))에 시작해요 · 오늘 \(today)" }
            return "녹음 시간이 정해져 있지 않아요. 설정에서 정해 주세요."
        case .recording:
            var s = "오늘 \(today) 기록"
            if rec.mediaPlaying { s += " · 영상·음악 소리 감지" }
            return s
        case .resting(let r):
            var s = "마이크는 켜 두고 저장하지 않아요 · 오늘 \(today)"
            if r == .manual, let u = rec.manualUntil { s = "\(Self.time(u))까지 쉬어요 · 오늘 \(today)" }
            if r == .quiet || r == .driving { s += "\n말소리가 들리면 바로 다시 기록해요." }
            if r == .sleep { s += "\n폰을 들면 다시 기록해요." }
            return s
        case .failed(let m): return m
        }
    }

    private var todayRecorded: TimeInterval {
        store.chunks(on: .now).reduce(0) { $0 + $1.duration }
    }

    // MARK: 처리 대기

    private var queueCard: some View {
        let pending = store.pending
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("폰 받아쓰기·요약").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("저장 \(ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file))")
                    .font(.system(size: 13)).foregroundStyle(Color.mgFg3)
            }
            if let id = queue.runningID {
                let c = store.chunk(id)
                Text("\(c.map { DayLogView.time($0.startedAt) } ?? "") 조각 \(queue.stage ?? "처리") 중 · \(Int(queue.progress * 100))%")
                    .font(.system(size: 13.5)).foregroundStyle(Color.mgFg2)
                ProgressView(value: queue.progress).tint(Color.accentMalgeul)
            }
            if let k = queue.summarizingDay {
                Text("\(DaySummaryLogic.date(fromKey: k).map(Self.dayLabel) ?? k) \(queue.stage ?? "요약") 중")
                    .font(.system(size: 13.5)).foregroundStyle(Color.mgFg2)
                ProgressView(value: queue.progress).tint(Color.accentMalgeul)
            }
            Text(pending.isEmpty ? "대기 중인 조각이 없어요."
                 : "대기 \(pending.count)조각 (\(Fmt.durationKo(Int(queue.pendingSeconds)))) · \(queue.runningID != nil ? (queue.manual ? "지금 바로 처리 중" : "처리 중") : gateText)")
                .font(.system(size: 13.5)).foregroundStyle(Color.mgFg2)
            if let e = queue.lastError {
                Text(e).font(.system(size: 12.5)).foregroundStyle(Color.mgDanger)
            }
            if !pending.isEmpty {
                if queue.runningID != nil || queue.summarizingDay != nil {
                    Button("멈추기") { queue.stopNow() }.buttonStyle(WebButtonStyle(kind: .ghost))
                } else {
                    Button { queue.runNow() } label: { Label("지금 바로 처리", systemImage: "waveform") }
                        .buttonStyle(WebButtonStyle(kind: .ghost))
                }
            }
            Text("받아쓰기는 이 아이폰 안에서만 해요. 처음 한 번 음성 인식 모델(약 40MB)과 화자 구분 모델을 내려받아요(내 녹음은 보내지 않아요).")
                .font(.system(size: 12)).foregroundStyle(Color.mgFg3)
            if store.overCapWarning {
                Text("저장 공간 상한을 넘었어요. 받아쓰기 전 조각은 지우지 않으니 충전해서 처리하거나 설정에서 상한을 늘려 주세요.")
                    .font(.system(size: 12.5)).foregroundStyle(Color.mgDanger)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.mgLine, lineWidth: 1))
    }

    // MARK: 검색

    private var searchResults: some View {
        let hits = store.search(query)
        return VStack(alignment: .leading, spacing: 0) {
            Text(hits.isEmpty ? "찾은 대본이 없어요." : "\(hits.count)곳\(hits.count >= 200 ? " 이상" : "")")
                .font(.system(size: 13)).foregroundStyle(Color.mgFg3).padding(14)
            ForEach(Array(hits.enumerated()), id: \.offset) { _, h in
                if let c = store.chunk(h.chunkID), let t = store.transcript(h.chunkID), h.line < t.lines.count {
                    Button { open = DayOpenTarget(chunkID: h.chunkID, line: h.line) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(DayLogView.dayLabel(c.startedAt)) \(DayLogView.time(c.startedAt.addingTimeInterval(t.lines[h.line].start))) · \(t.display(t.lines[h.line].speaker))")
                                .font(.system(size: 12.5)).foregroundStyle(Color.mgFg3)
                            Text(h.text).font(.system(size: 14.5)).foregroundStyle(Color.mgFg).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Color.mgLine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.mgLine, lineWidth: 1))
    }

    private var gateText: String {
        switch queue.gate {
        case .allowed: "조건 충족"
        case .blocked(let why): why
        }
    }

    // MARK: 날짜·타임라인

    private var dayPicker: some View {
        let days = Array(Set(store.days + [Calendar.current.startOfDay(for: .now)])).sorted(by: >)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(days, id: \.self) { d in
                    Button { day = d } label: {
                        Text(Self.dayLabel(d))
                            .font(.system(size: 14, weight: d == day ? .semibold : .regular))
                            .foregroundStyle(d == day ? Color.white : Color.mgFg2)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(Capsule().fill(d == day ? Color.accentMalgeul : Color.white))
                            .overlay(Capsule().stroke(d == day ? Color.clear : Color.mgLine2, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private enum Row: Identifiable {
        case chunk(DayChunk), event(DayEvent)
        var id: String {
            switch self {
            case .chunk(let c): return "c" + c.id
            case .event(let e): return "e" + e.id.uuidString
            }
        }
        var at: Date {
            switch self {
            case .chunk(let c): return c.startedAt
            case .event(let e): return e.at
            }
        }
    }

    private var timeline: some View {
        let rows = (store.chunks(on: day).map(Row.chunk) + store.events(on: day).map(Row.event))
            .sorted { $0.at > $1.at }
        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text("이 날의 기록이 없어요.").font(.system(size: 14)).foregroundStyle(Color.mgFg3).padding(16)
            }
            ForEach(rows) { row in
                switch row {
                case .chunk(let c): chunkRow(c)
                case .event(let e): eventRow(e)
                }
                Divider().overlay(Color.mgLine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.mgLine, lineWidth: 1))
    }

    private func chunkRow(_ c: DayChunk) -> some View {
        let t = store.transcript(c.id)
        return HStack(alignment: .top, spacing: 12) {
            Button { player.toggle(c) } label: {
                Image(systemName: player.playingID == c.id ? "stop.fill" : "play.fill")
                    .font(.system(size: 13)).foregroundStyle(c.hasAudio ? Color.accentMalgeul : Color.mgFg4)
                    .frame(width: 34, height: 34).background(Circle().fill(Color.mgAccentWeak))
            }
            .buttonStyle(.plain)
            .disabled(c.endedAt == nil || !c.hasAudio)
            .accessibilityLabel(player.playingID == c.id ? "멈추기" : "듣기")
            Button { if c.endedAt != nil { open = DayOpenTarget(chunkID: c.id, line: nil) } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("\(Self.time(c.startedAt))–\(c.endedAt.map(Self.time) ?? "지금")")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(Color.mgFg)
                        if c.highlighted { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Color.accentMalgeul) }
                        if c.endedAt == nil { Pill(text: "기록 중") }
                        if queue.runningID == c.id { Pill(text: "받아쓰는 중") }
                    }
                    Text(chunkSubtitle(c, t)).font(.system(size: 12.5)).foregroundStyle(Color.mgFg3)
                    if let t, !t.lines.isEmpty {
                        Text(DayTranscriptLogic.preview(t)).font(.system(size: 13.5)).foregroundStyle(Color.mgFg2)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func chunkSubtitle(_ c: DayChunk, _ t: DayTranscript?) -> String {
        var parts = [Fmt.durationKo(Int(c.duration)), "말소리 \(Fmt.durationKo(Int(c.speechSeconds)))"]
        if let t {
            if let s = t.skipped { parts.append(s) } else { parts.append("\(t.lines.count)줄") }
        } else if c.endedAt != nil {
            parts.append("받아쓰기 전")
        }
        if !c.hasAudio { parts.append("소리 지움") }
        return parts.joined(separator: " · ")
    }

    private func eventRow(_ e: DayEvent) -> some View {
        HStack(spacing: 8) {
            Text(Self.time(e.at)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Color.mgFg3).frame(width: 44, alignment: .leading)
            Image(systemName: Self.icon(e.kind)).font(.system(size: 11)).foregroundStyle(Color.mgFg3)
            Text(Self.eventText(e)).font(.system(size: 13)).foregroundStyle(Color.mgFg2)
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Color.mgBg2.opacity(0.5))
    }

    // MARK: 형식

    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
    static func when(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : (Calendar.current.isDateInTomorrow(d) ? "내일 HH:mm" : "M월 d일(E) HH:mm")
        return f.string(from: d)
    }
    static func dayLabel(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "오늘" }
        if Calendar.current.isDateInYesterday(d) { return "어제" }
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "M월 d일(E)"; return f.string(from: d)
    }
    static func icon(_ k: DayEvent.Kind) -> String {
        switch k {
        case .start: "play.circle"
        case .stop: "stop.circle"
        case .pause: "pause.circle"
        case .resume: "record.circle"
        case .mediaOn, .mediaOff: "music.note"
        case .highlight: "star"
        case .interrupted, .failed: "exclamationmark.triangle"
        }
    }
    static func eventText(_ e: DayEvent) -> String {
        switch e.kind {
        case .start: "기록 시작"
        case .stop: "기록 끝" + (e.note.map { " (\($0))" } ?? "")
        case .pause: "쉬기 · \(e.reason?.label ?? "")"
        case .resume: "다시 기록" + (e.reason.map { " (\($0.label) 끝)" } ?? "")
        case .mediaOn: "영상·음악 소리 시작"
        case .mediaOff: "영상·음악 소리 끝"
        case .highlight: "중요 표시"
        case .interrupted: "끊김" + (e.note.map { " · \($0)" } ?? "")
        case .failed: "멈춤" + (e.note.map { " · \($0)" } ?? "")
        }
    }
}

struct DayOpenTarget: Identifiable {
    var chunkID: String
    var line: Int?
    var id: String { chunkID + "#" + String(line ?? -1) }
}

private struct LevelBar: View {
    let level: Float
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.mgBg3)
                Capsule().fill(Color.accentMalgeul).frame(width: g.size.width * CGFloat(level))
            }
        }
        .frame(width: 60, height: 6)
    }
}
#endif
