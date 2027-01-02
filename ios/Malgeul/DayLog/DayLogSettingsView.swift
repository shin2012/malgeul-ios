#if os(iOS)
import SwiftUI

/// 하루 기록 설정 — 회의 녹음 설정과 별개
struct DayLogSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = DayLogStore.shared
    @StateObject private var rec = DayRecorder.shared
    @State private var confirmDelete = false

    private static let weekdays: [(Int, String)] = [(2, "월"), (3, "화"), (4, "수"), (5, "목"), (6, "금"), (7, "토"), (1, "일")]

    var body: some View {
        NavigationStack {
            Form {
                scheduleSection
                recordingSection
                processingSection
                summarySection
                sensorSection
                voicesSection
                retentionSection
                dataSection
            }
            .navigationTitle("하루 기록 설정")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
            }
            .alert("하루 기록을 모두 지울까요?", isPresented: $confirmDelete) {
                Button("모두 삭제", role: .destructive) { store.deleteAll(except: nil) }
                Button("취소", role: .cancel) {}
            } message: {
                Text("하루 기록의 녹음 파일·대본·요약·타임라인을 모두 지워요. 이름 붙인 목소리 목록과 설정은 남아요. 회의 녹음은 지우지 않아요.")
            }
            .onChange(of: store.settings) { _, _ in
                DayJobQueue.shared.refresh()
                Task { await rec.reconcile(foreground: true) }
                if store.settings.summary.enabled && store.settings.summary.notify { Task { await DayNotifications.requestPermission() } }
            }
        }
    }

    // MARK: 녹음 시간

    private var scheduleSection: some View {
        Section {
            ForEach(Self.weekdays, id: \.0) { wd, name in
                let windows = store.settings.schedule.days[wd] ?? []
                NavigationLink {
                    DayWindowsEditor(title: "\(name)요일", windows: Binding(
                        get: { store.settings.schedule.days[wd] ?? [] },
                        set: { store.settings.schedule.days[wd] = $0 }))
                } label: {
                    LabeledContent(name) {
                        Text(windows.isEmpty ? "끔" : windows.map(\.label).joined(separator: ", "))
                    }
                }
            }
            Picker("녹음 시간 밖에서는", selection: $store.settings.offSchedule) {
                ForEach(OffScheduleMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            Toggle("시작 시각 알림", isOn: $store.settings.startReminder)
        } header: {
            Text("녹음 시간")
        } footer: {
            Text("아이폰은 꺼진 앱이 스스로 녹음을 시작할 수 없어요. ‘완전히 끄기’면 시작 시각에 알림을 보내고, 누르면 바로 기록해요. ‘쉬면서 대기’는 마이크를 켜 둔 채 저장만 하지 않다가 시간이 되면 저절로 기록해요.")
        }
    }

    // MARK: 녹음

    private var recordingSection: some View {
        Section {
            Picker("파일 나누기", selection: $store.settings.chunkMinutes) {
                Text("15분").tag(15)
                Text("30분").tag(30)
                Text("60분").tag(60)
            }
            Picker("음질", selection: $store.settings.bitrate) {
                Text("낮음 (시간당 약 11MB)").tag(24_000)
                Text("보통 (시간당 약 14MB)").tag(32_000)
                Text("높음 (시간당 약 22MB)").tag(48_000)
            }
        } header: { Text("녹음") } footer: {
            Text("폰 마이크로만 녹음해요. 이어폰을 써도 음악 음질은 그대로예요. 다음 파일부터 적용돼요.")
        }
    }

    // MARK: 처리 조건

    private var processingSection: some View {
        Section {
            Picker("받아쓰기·요약", selection: $store.settings.gate.condition) {
                ForEach(ProcessingCondition.allCases) { Text($0.label).tag($0) }
            }
            if store.settings.gate.condition == .chargingOrBattery {
                Picker("배터리 하한", selection: $store.settings.gate.minBattery) {
                    ForEach([0.2, 0.3, 0.4, 0.5, 0.6, 0.8], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
                }
            }
            Picker("받아쓰기 엔진", selection: $store.settings.asrEngine) {
                ForEach(DayASREngine.allCases) { Text($0.label).tag($0) }
            }
            Toggle("기기가 뜨거우면 멈춤", isOn: $store.settings.gate.stopWhenHot)
            Toggle("저전력 모드면 멈춤", isOn: $store.settings.gate.stopOnLowPower)
        } header: { Text("무거운 작업 조건") } footer: {
            Text("녹음은 늘 가볍게 하고, 받아쓰기·요약은 이 조건일 때만 폰 안에서 해요. 하루 화면의 ‘지금 바로 처리’로 조건과 상관없이 바로 돌릴 수도 있어요. tinyasr는 한국어 모델(약 38MB)을 허깅페이스에서 처음 한 번 내려받아요 — 녹음은 보내지 않아요. 엔진을 바꾼 뒤 예전 날은 하루 요약의 ⋯ > ‘이 날 다시 받아쓰기’로 다시 받아쓸 수 있어요.")
        }
    }

    // MARK: 요약·알림

    private var summarySection: some View {
        Section {
            Toggle("하루 요약 만들기", isOn: $store.settings.summary.enabled)
            if store.settings.summary.enabled {
                HStack {
                    Text("만들기 시작")
                    Spacer()
                    MinutePicker(minutes: $store.settings.summary.buildMinute)
                }
                Toggle("요약 알림", isOn: $store.settings.summary.notify)
                if store.settings.summary.notify {
                    Toggle("만들어지면 바로 알림", isOn: $store.settings.summary.immediate)
                    if !store.settings.summary.immediate {
                        HStack {
                            Text("알림 시각")
                            Spacer()
                            MinutePicker(minutes: $store.settings.summary.notifyMinute)
                        }
                    }
                    Toggle("알림에 요약 미리 보기", isOn: $store.settings.summary.preview)
                }
                LabeledContent("기기 안 모델", value: DaySummarizer.status == .ready ? "사용 가능" : "사용 불가")
                if let why = DaySummarizer.status.reason {
                    Text(why).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: { Text("요약·알림") } footer: {
            Text("요약은 이 아이폰 안의 애플 모델로만 만들어요(애플 서버 모델도 쓰지 않아요). 만들기 시작 시각이 지나면 충전 중일 때 그날 요약을 만들고, 지난 날은 언제든 만들어요. 알림은 기본으로 ‘하루 요약이 준비됐어요’만 보여서 잠금 화면에 내용이 드러나지 않아요. 할 일·약속은 ‘추가’를 누른 것만 미리 알림·캘린더에 넣어요 — 그 앱이 아이클라우드와 동기화하면 그 규칙을 따라요.")
        }
    }

    // MARK: 자동 쉬기

    private var sensorSection: some View {
        Section {
            Toggle("잠", isOn: $store.settings.sensors.sleep)
            if store.settings.sensors.sleep {
                HStack {
                    Text("시간").foregroundStyle(.secondary)
                    Spacer()
                    MinutePicker(minutes: $store.settings.sensors.sleepWindow.start)
                    Text("~")
                    MinutePicker(minutes: $store.settings.sensors.sleepWindow.end)
                }
                Picker("움직임 없이", selection: $store.settings.sensors.sleepStillMinutes) {
                    ForEach([10, 20, 30, 60], id: \.self) { Text("\($0)분").tag($0) }
                }
            }
            Toggle("혼자 운전 중", isOn: $store.settings.sensors.driving)
            if store.settings.sensors.driving {
                Picker("말소리 없이", selection: $store.settings.sensors.drivingQuietSeconds) {
                    ForEach([30, 60, 120, 300], id: \.self) { Text($0 < 60 ? "\($0)초" : "\($0 / 60)분").tag($0) }
                }
            }
            Toggle("오래 조용함", isOn: $store.settings.sensors.quiet)
            if store.settings.sensors.quiet {
                Picker("조용한 시간", selection: $store.settings.sensors.quietMinutes) {
                    ForEach([5, 10, 20, 30, 60], id: \.self) { Text("\($0)분").tag($0) }
                }
            }
            Toggle("영상·음악 소리 표시", isOn: $store.settings.sensors.media)
        } header: { Text("자동 쉬기") } footer: {
            Text("잠: 정한 시간에 충전 중이고 움직임이 없으면 쉬고, 폰을 들면 다시 기록해요. 운전·조용함: 말소리가 들리면 바로 다시 기록해요(쉬던 마지막 1분도 함께 남김). 영상·음악 소리는 기록하되 표시해 두고 나중에 받아쓰기에서 빼요. 통화와 회의 녹음 중에는 항상 쉬어요.")
        }
    }

    // MARK: 목소리

    private var voicesSection: some View {
        Section {
            if store.people.isEmpty {
                Text("아직 없어요").foregroundStyle(.secondary)
            }
            ForEach(store.people) { p in
                HStack {
                    Text(p.name)
                    if p.isMe { Text("나").font(.caption).foregroundStyle(Color.accentMalgeul) }
                    Spacer()
                    Text("목소리 \(p.samples.count)개").font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("삭제", role: .destructive) { store.deletePerson(p) }
                    if !p.isMe { Button("나로 지정") { store.setMe(p) } }
                }
            }
        } header: { Text("이름 붙인 목소리") } footer: {
            Text("대본에서 화자를 눌러 ‘나’나 이름을 붙이면 그 목소리를 이 아이폰에만 기억해 두고, 다음 조각부터 자동으로 ‘(추정)’을 붙여요. 회의 노트의 목소리 자료와는 따로예요. 왼쪽으로 밀어 삭제.")
        }
    }

    // MARK: 보관

    private var retentionSection: some View {
        Section {
            Picker("원본 녹음", selection: $store.settings.retention.audioDays) {
                ForEach(RetentionSettings.audioChoices, id: \.self) { Text(RetentionSettings.daysLabel($0)).tag($0) }
            }
            Picker("중요 표시한 부분", selection: $store.settings.retention.highlightDays) {
                ForEach(RetentionSettings.highlightChoices, id: \.self) { Text(RetentionSettings.daysLabel($0)).tag($0) }
            }
            Picker("저장 공간 상한", selection: $store.settings.retention.capBytes) {
                ForEach(RetentionSettings.capChoices, id: \.self) { Text("\($0 / 1_073_741_824)GB").tag($0) }
            }
            LabeledContent("지금 사용", value: ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file))
        } header: { Text("보관") } footer: {
            Text("보관 기간은 받아쓰기가 끝난 때부터 세요. 기간이 지나면 소리만 지우고 대본은 남겨요. 받아쓰기 전 녹음은 지우지 않아요. 상한을 넘으면 처리 끝난 오래된 녹음부터 지워요.")
        }
    }

    // MARK: 데이터

    private var dataSection: some View {
        Section {
            Button("하루 기록 모두 삭제", role: .destructive) { confirmDelete = true }
        } header: { Text("데이터") } footer: {
            Text("하루 기록은 이 아이폰에만 저장돼요. 서버·아이클라우드(백업 포함)로 보내지 않아요. 폰을 바꾸면 옮겨지지 않아요. 회의 녹음과는 따로 보관돼요.")
        }
    }
}

/// 요일별 녹음 구간 편집
private struct DayWindowsEditor: View {
    let title: String
    @Binding var windows: [DayWindow]

    var body: some View {
        Form {
            Section {
                ForEach(windows.indices, id: \.self) { i in
                    HStack {
                        MinutePicker(minutes: Binding(get: { i < windows.count ? windows[i].start : 0 },
                                                      set: { if i < windows.count { windows[i].start = $0 } }))
                        Text("~")
                        MinutePicker(minutes: Binding(get: { i < windows.count ? windows[i].end : 0 },
                                                      set: { if i < windows.count { windows[i].end = $0 } }))
                        Spacer()
                        Button(role: .destructive) { if i < windows.count { windows.remove(at: i) } } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.borderless)
                    }
                }
                Button { windows.append(windows.isEmpty ? .hm(8, 0, 20, 0) : .hm(20, 0, 22, 0)) } label: {
                    Label("구간 추가", systemImage: "plus")
                }
            } footer: {
                Text(windows.isEmpty ? "이 요일에는 기록하지 않아요." : "끝 시각이 시작보다 이르면 다음 날 그 시각까지예요.")
            }
        }
        .navigationTitle(title)
        .inlineTitle()
    }
}

/// 분(0시부터) ↔ 시각 선택
private struct MinutePicker: View {
    @Binding var minutes: Int
    var body: some View {
        DatePicker("", selection: Binding(
            get: { Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval((minutes % 1440) * 60)) },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
            .labelsHidden()
    }
}
#endif
