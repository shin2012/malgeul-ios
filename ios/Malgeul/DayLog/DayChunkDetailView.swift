#if os(iOS)
import SwiftUI

/// 하루 기록 조각 하나의 대본 — 재생, 화자 이름 붙이기(나·다른 사람)
struct DayChunkDetailView: View {
    let chunkID: String
    var focusLine: Int?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = DayLogStore.shared
    @StateObject private var player = DayPlayer.shared
    @StateObject private var queue = DayJobQueue.shared
    @State private var naming: String?          // 이름 붙일 라벨
    @State private var nameText = ""

    var body: some View {
        NavigationStack {
            Group {
                if let c = store.chunk(chunkID) {
                    content(c)
                } else {
                    Text("이 조각은 지워졌어요.").foregroundStyle(Color.mgFg3).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color.mgBg2)
            .navigationTitle(store.chunk(chunkID).map { "\(DayLogView.dayLabel($0.startedAt)) \(DayLogView.time($0.startedAt))" } ?? "대본")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
            .alert("이름 붙이기", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("이름", text: $nameText)
                Button("저장") {
                    if let l = naming { store.assign(chunk: chunkID, label: l, name: nameText, isMe: false) }
                    naming = nil
                }
                Button("취소", role: .cancel) { naming = nil }
            } message: {
                Text("이 목소리를 폰에 기억해 두고, 다음 조각부터 자동으로 추정해요.")
            }
        }
        .onDisappear { player.stop() }
    }

    @ViewBuilder
    private func content(_ c: DayChunk) -> some View {
        let t = store.transcript(chunkID)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header(c, t)
                    if let t, !t.lines.isEmpty {
                        speakerBar(t)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(t.lines.enumerated()), id: \.offset) { i, l in
                                lineRow(c, t, i, l).id(i)
                                if i < t.lines.count - 1 { Divider().overlay(Color.mgLine) }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.mgLine, lineWidth: 1))
                    } else {
                        Text(emptyText(c, t)).font(.system(size: 14)).foregroundStyle(Color.mgFg3).padding(.top, 8)
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                if let f = focusLine { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(f, anchor: .center) } }
            }
        }
    }

    private func emptyText(_ c: DayChunk, _ t: DayTranscript?) -> String {
        if let t { return t.skipped ?? "알아들은 말이 없어요." }
        if queue.runningID == c.id { return "받아쓰는 중이에요…" }
        return "아직 받아쓰기 전이에요. 처리 조건(기본: 충전 중)이 되면 폰 안에서 받아써요."
    }

    private func header(_ c: DayChunk, _ t: DayTranscript?) -> some View {
        HStack(spacing: 12) {
            Button { player.toggle(c) } label: {
                Image(systemName: player.playingID == c.id ? "stop.fill" : "play.fill")
                    .font(.system(size: 15)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Circle().fill(c.hasAudio ? Color.accentMalgeul : Color.mgFg4))
            }
            .buttonStyle(.plain)
            .disabled(!c.hasAudio || c.endedAt == nil)
            .accessibilityLabel(player.playingID == c.id ? "멈추기" : "처음부터 듣기")
            VStack(alignment: .leading, spacing: 2) {
                Text("\(DayLogView.time(c.startedAt))–\(c.endedAt.map(DayLogView.time) ?? "지금") · \(Fmt.durationKo(Int(c.duration)))")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.mgFg)
                Text(c.hasAudio ? "줄을 누르면 그 부분부터 들어요." : "보관 기간이 지나 소리는 지웠어요. 대본만 남아 있어요.")
                    .font(.system(size: 12.5)).foregroundStyle(Color.mgFg3)
                if let t, t.mediaDropped > 0 {
                    Text("영상·음악 소리 \(t.mediaDropped)줄은 뺐어요.").font(.system(size: 12.5)).foregroundStyle(Color.mgFg3)
                }
            }
            Spacer()
        }
    }

    /// 화자 목록 — 눌러서 이름 붙이기
    private func speakerBar(_ t: DayTranscript) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(t.speakers, id: \.self) { l in
                speakerMenu(t, l) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle").font(.system(size: 12))
                        Text(t.display(l)).font(.system(size: 13.5))
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }
                    .foregroundStyle(Color.mgFg2)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Capsule().fill(Color.white))
                    .overlay(Capsule().stroke(Color.mgLine2, lineWidth: 1))
                }
            }
        }
    }

    private func speakerMenu<L: View>(_ t: DayTranscript, _ label: String, @ViewBuilder _ content: () -> L) -> some View {
        Menu {
            Button { store.assign(chunk: chunkID, label: label, name: "나", isMe: true) } label: { Label("나", systemImage: "person.fill") }
            ForEach(store.people.filter { !$0.isMe }) { p in
                Button(p.name) { store.assign(chunk: chunkID, label: label, name: p.name, isMe: false) }
            }
            Button { nameText = ""; naming = label } label: { Label("새 이름…", systemImage: "plus") }
            if t.names[label] != nil {
                Button(role: .destructive) { store.unassign(chunk: chunkID, label: label) } label: { Label("이름 지우기", systemImage: "xmark") }
            }
        } label: { content() }
    }

    private func lineRow(_ c: DayChunk, _ t: DayTranscript, _ i: Int, _ l: DayLine) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(DayChunkDetailView.clock(c.startedAt.addingTimeInterval(l.start)))
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.mgFg3)
                .frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                speakerMenu(t, l.speaker) {
                    Text(t.display(l.speaker)).font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(t.names[l.speaker] == nil ? Color.mgFg3 : Color.accentMalgeul)
                }
                Text(l.text).font(.system(size: 15)).foregroundStyle(Color.mgFg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { player.play(c, at: l.start) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(focusLine == i ? Color.mgAccentWeak.opacity(0.6) : Color.clear)
    }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "HH:mm:ss"; return f.string(from: d)
    }
}
#endif
