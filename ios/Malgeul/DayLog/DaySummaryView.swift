#if os(iOS)
import SwiftUI
import EventKit
import EventKitUI

/// 하루 화면의 요약 카드 — 하루 개요, 만난 사람, 결정, 할 일(미리 알림), 약속(캘린더), 기억할 말, 대화별 요약
struct DaySummaryCard: View {
    let day: Date
    var onOpen: (DayOpenTarget) -> Void
    @ObservedObject private var store = DayLogStore.shared
    @ObservedObject private var queue = DayJobQueue.shared
    @State private var addError: String?
    @State private var calendarDraft: DayAppointment?
    @State private var confirmRebuild = false
    @State private var confirmRetranscribe = false

    private var key: String { DaySummaryLogic.key(day) }

    var body: some View {
        let sum = store.summaryDay(key)
        let hasSpeech = store.hasSpeech(on: day)
        if store.settings.summary.enabled && (hasSpeech || sum != nil) {
            VStack(alignment: .leading, spacing: 12) {
                header(sum)
                if let d = sum?.digest {
                    if let f = d.failed { note(f, danger: true) }
                    else if !d.overview.isEmpty {
                        Text(d.overview).font(.system(size: 15)).foregroundStyle(Color.mgFg).fixedSize(horizontal: false, vertical: true)
                    }
                }
                statusLine(sum, hasSpeech: hasSpeech)
                if let sum, !sum.convs.isEmpty { details(sum) }
                Text("이 아이폰 안의 애플 모델이 만든 정리라 틀릴 수 있어요. 대화를 누르면 원문 대본을 볼 수 있어요.")
                    .font(.system(size: 12)).foregroundStyle(Color.mgFg3)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.mgLine, lineWidth: 1))
            .sheet(item: $calendarDraft) { a in
                DayEventEditor(appointment: a, note: note(forConv: a.convID)) { saved in
                    if saved { store.markAdded(day: key, appointment: a.id) }
                    calendarDraft = nil
                }
                .ignoresSafeArea()
            }
            .alert("추가하지 못했어요", isPresented: Binding(get: { addError != nil }, set: { if !$0 { addError = nil } })) {
                Button("확인", role: .cancel) {}
            } message: { Text(addError ?? "") }
            .confirmationDialog("이 날을 다시 받아쓸까요?", isPresented: $confirmRetranscribe, titleVisibility: .visible) {
                Button("다른 엔진으로 받아쓴 조각만") { queue.retranscribe(day, all: false) }
                Button("모든 조각") { queue.retranscribe(day, all: true) }
                Button("취소", role: .cancel) {}
            } message: {
                Text("소리가 남아 있는 조각을 지금 엔진(\(store.settings.asrEngine.label))으로 다시 받아쓰고 요약도 새로 만들어요. 그 조각의 화자에 붙인 이름은 다시 붙여야 해요(목소리로 자동 추정은 돼요). 바로 시작해요.")
            }
            .alert("요약을 다시 만들까요?", isPresented: $confirmRebuild) {
                Button("다시 만들기") { queue.summarizeNow(day, rebuild: true) }
                Button("취소", role: .cancel) {}
            } message: { Text("이 날의 요약을 지우고 처음부터 다시 만들어요. 미리 알림·캘린더에 ‘추가함’ 표시는 사라져요(이미 추가한 항목은 그대로예요).") }
        }
    }

    // MARK: 머리

    private func header(_ sum: DaySummaryDay?) -> some View {
        HStack {
            Text("하루 요약").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.mgFg)
            Spacer()
            if queue.summarizingDay == key {
                ProgressView().controlSize(.small)
            } else {
                Menu {
                    if DaySummarizer.status == .ready {
                        Button { queue.summarizeNow(day) } label: { Label("지금 요약", systemImage: "sparkles") }
                        if sum != nil {
                            Button { confirmRebuild = true } label: { Label("요약 처음부터 다시 만들기", systemImage: "arrow.clockwise") }
                        }
                    }
                    Button { confirmRetranscribe = true } label: { Label("이 날 다시 받아쓰기", systemImage: "waveform") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.mgFg2)
                        .frame(width: 36, height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel("요약 메뉴")
            }
        }
    }

    /// 아직 안 만들었거나 만드는 중일 때의 안내
    @ViewBuilder private func statusLine(_ sum: DaySummaryDay?, hasSpeech: Bool) -> some View {
        if queue.summarizingDay == key {
            note("\(queue.stage ?? "요약") 중…")
        } else if let why = DaySummarizer.status.reason {
            if sum?.digest == nil { note(why) }
        } else if hasSpeech {
            let work = DaySummaryLogic.work(store.conversations(on: day), existing: sum)
            let pendingChunks = store.chunks(on: day).contains { $0.processedAt == nil && $0.endedAt != nil }
            if !work.todo.isEmpty || work.digestStale {
                VStack(alignment: .leading, spacing: 8) {
                    note(waitingText(pendingChunks: pendingChunks, newConvs: work.todo.count, hasDigest: sum?.digest != nil))
                    Button { queue.summarizeNow(day) } label: { Label("지금 요약", systemImage: "sparkles") }
                        .buttonStyle(WebButtonStyle(kind: .ghost, small: true))
                }
            }
        }
        if let e = queue.summaryError { note(e, danger: true) }
    }

    private func waitingText(pendingChunks: Bool, newConvs: Int, hasDigest: Bool) -> String {
        let s = store.settings.summary
        var t = hasDigest ? "새 대화 \(newConvs)개가 아직 요약에 없어요." : "아직 요약 전이에요."
        if pendingChunks { t += " 받아쓰기가 끝나면 만들어요." }
        else if !DaySummaryLogic.shouldBuild(day: day, now: .now, settings: s) {
            t += " \(DayLogView.time(Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(s.buildMinute * 60))))부터 충전 중일 때 만들어요."
        } else if !queue.gate.allowed { t += " 충전기를 꽂으면 만들어요." }
        return t
    }

    // MARK: 내용

    @ViewBuilder private func details(_ sum: DaySummaryDay) -> some View {
        let people = sum.people
        if !people.isEmpty {
            section("만난 사람") {
                FlowLayout(spacing: 6) {
                    ForEach(people, id: \.self) { p in
                        Text(p).font(.system(size: 13.5)).foregroundStyle(Color.mgFg2)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Capsule().fill(Color.mgBg2))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        let decisions = sum.decisions
        if !decisions.isEmpty {
            section("정한 것") {
                ForEach(Array(decisions.enumerated()), id: \.offset) { _, d in bullet(d.text) { open(conv: d.convID, sum) } }
            }
        }
        let todos = sum.todos
        if !todos.isEmpty {
            section("할 일") {
                ForEach(todos) { t in
                    HStack(alignment: .top, spacing: 8) {
                        bullet(t.text + (t.due.isEmpty ? "" : " · \(dueLabel(t.due))")) { open(conv: t.convID, sum) }
                        addButton(done: t.addedAt != nil, label: "미리 알림") { addReminder(t) }
                    }
                }
            }
        }
        let appts = sum.appointments
        if !appts.isEmpty {
            section("약속·일정") {
                ForEach(appts) { a in
                    HStack(alignment: .top, spacing: 8) {
                        bullet([a.title, a.when.isEmpty ? nil : dueLabel(a.when), a.place.isEmpty ? nil : a.place].compactMap { $0 }.joined(separator: " · ")) {
                            open(conv: a.convID, sum)
                        }
                        addButton(done: a.addedAt != nil, label: "캘린더") { calendarDraft = a }
                    }
                }
            }
        }
        let quotes = sum.quotes
        if !quotes.isEmpty {
            section("기억할 말") {
                ForEach(Array(quotes.enumerated()), id: \.offset) { _, q in
                    Button { open(conv: q.convID, sum) } label: {
                        Text("“\(q.text)”").font(.system(size: 14).italic()).foregroundStyle(Color.mgFg2)
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        section("대화 \(sum.convs.count)개") {
            VStack(spacing: 0) {
                ForEach(sum.convs) { c in
                    Button { if let r = c.firstRef { onOpen(DayOpenTarget(chunkID: r.chunkID, line: r.line)) } } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(DaySummaryLogic.title(c)).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Color.mgFg)
                            if let f = c.failed {
                                Text(f).font(.system(size: 13)).foregroundStyle(Color.mgFg3)
                            } else {
                                ForEach(Array(c.summary.enumerated()), id: \.offset) { _, l in
                                    Text(l).font(.system(size: 13.5)).foregroundStyle(Color.mgFg2).multilineTextAlignment(.leading)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if c.id != sum.convs.last?.id { Divider().overlay(Color.mgLine) }
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.mgFg3)
            content()
        }
    }

    private func bullet(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Circle().fill(Color.mgFg4).frame(width: 4, height: 4).offset(y: -3)
                Text(text).font(.system(size: 14.5)).foregroundStyle(Color.mgFg).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func addButton(done: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(done ? "추가함" : label, systemImage: done ? "checkmark" : "plus")
                .font(.system(size: 12.5, weight: .medium)).labelStyle(.titleAndIcon)
                .foregroundStyle(done ? Color.mgFg3 : Color.accentMalgeul)
                .padding(.horizontal, 9).frame(height: 28)
                .overlay(Capsule().stroke(done ? Color.mgLine : Color.accentMalgeul.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(done)
        .accessibilityLabel(done ? "\(label)에 추가함" : "\(label)에 추가")
    }

    private func note(_ s: String, danger: Bool = false) -> some View {
        Text(s).font(.system(size: 13.5)).foregroundStyle(danger ? Color.mgDanger : Color.mgFg2).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 동작

    private func open(conv id: String, _ sum: DaySummaryDay) {
        if let r = sum.convs.first(where: { $0.id == id })?.firstRef { onOpen(DayOpenTarget(chunkID: r.chunkID, line: r.line)) }
    }

    private func note(forConv id: String) -> String {
        let c = store.summaryDay(key)?.convs.first { $0.id == id }
        return "말글 하루 기록 · \(DayLogView.dayLabel(day)) " + (c.map { DaySummaryLogic.title($0) } ?? "")
    }

    private func addReminder(_ t: DayTodo) {
        Task {
            do {
                try await DayReminders.add(t, note: note(forConv: t.convID))
                store.markAdded(day: key, todo: t.id)
            } catch { addError = error.localizedDescription }
        }
    }

    private func dueLabel(_ s: String) -> String {
        guard let w = DaySummaryLogic.parseWhen(s) else { return s }
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = w.hasTime ? "M월 d일(E) HH:mm" : "M월 d일(E)"
        return f.string(from: w.date)
    }
}

/// 캘린더 일정 초안 — 시스템 편집 화면(권한 없이 사용자가 직접 저장). 저장을 눌러야 추가됨
struct DayEventEditor: UIViewControllerRepresentable {
    let appointment: DayAppointment
    let note: String
    var onDone: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let e = EKEvent(eventStore: store)
        e.title = appointment.title
        e.location = appointment.place.isEmpty ? nil : appointment.place
        e.notes = note
        if let w = DaySummaryLogic.parseWhen(appointment.when) {
            if w.hasTime {
                e.startDate = w.date
                e.endDate = w.date.addingTimeInterval(3600)
            } else {
                e.isAllDay = true
                e.startDate = w.date
                e.endDate = w.date
            }
        } else {
            // 시각을 모르면 다음 정각으로 두고 사용자가 고침
            let next = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
            e.startDate = next
            e.endDate = next.addingTimeInterval(3600)
        }
        let vc = EKEventEditViewController()
        vc.eventStore = store
        vc.event = e
        vc.editViewDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onDone: (Bool) -> Void
        init(onDone: @escaping (Bool) -> Void) { self.onDone = onDone }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onDone(action == .saved)
        }
    }
}
#endif
