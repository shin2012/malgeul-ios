#if os(iOS)
import Foundation
import UIKit
import CoreMotion
import CallKit
import AVFoundation

/// 하루 기록용 폰 센서: 움직임(정지·자동차), 충전·배터리·저전력·온도, 통화, 다른 앱 소리.
/// 위치는 쓰지 않음(1단계). 값은 폰 밖으로 나가지 않는다.
@MainActor
final class DaySensors: NSObject, ObservableObject, CXCallObserverDelegate {
    static let shared = DaySensors()

    @Published private(set) var charging = false
    @Published private(set) var battery: Double = -1
    @Published private(set) var lowPower = false
    @Published private(set) var hot = false
    @Published private(set) var automotive = false
    @Published private(set) var stillSince: Date?
    @Published private(set) var inCall = false
    @Published private(set) var otherAudio = false
    @Published private(set) var motionAvailable = CMMotionActivityManager.isActivityAvailable()
    @Published private(set) var motionDenied = false

    private let motion = CMMotionActivityManager()
    private let calls = CXCallObserver()
    private var running = false
    private var observers: [NSObjectProtocol] = []

    var gateInputs: GateInputs { .init(charging: charging, battery: battery, lowPower: lowPower, hot: hot) }

    /// 충전·배터리 감시는 앱이 켜져 있는 동안 늘 (처리 조건 판단용)
    func startPower() {
        guard observers.isEmpty else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshPower() }
        })
        observers.append(nc.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshPower() }
        })
        observers.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshPower() }
        })
        observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshPower() }
        })
        refreshPower()
    }

    func refreshPower() {
        let st = UIDevice.current.batteryState
        charging = st == .charging || st == .full
        battery = Double(UIDevice.current.batteryLevel)
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let t = ProcessInfo.processInfo.thermalState
        hot = t == .serious || t == .critical
    }

    /// 녹음하는 동안만 움직임·통화 감시
    func startActivity() {
        guard !running else { return }
        running = true
        calls.setDelegate(self, queue: .main)
        inCall = calls.calls.contains { !$0.hasEnded }
        guard CMMotionActivityManager.isActivityAvailable() else { motionAvailable = false; return }
        motionDenied = CMMotionActivityManager.authorizationStatus() == .denied || CMMotionActivityManager.authorizationStatus() == .restricted
        motion.startActivityUpdates(to: .main) { [weak self] a in
            guard let a else { return }
            Task { @MainActor in self?.apply(a) }
        }
    }

    func stopActivity() {
        guard running else { return }
        running = false
        motion.stopActivityUpdates()
        automotive = false
        stillSince = nil
    }

    private func apply(_ a: CMMotionActivity) {
        motionDenied = false
        // 신뢰도 낮은 판정은 무시 (주머니 속 흔들림)
        guard a.confidence != .low || a.stationary else { return }
        automotive = a.automotive
        if a.stationary && !a.walking && !a.running && !a.cycling && !a.automotive {
            if stillSince == nil { stillSince = a.startDate }
        } else if a.walking || a.running || a.cycling || a.automotive {
            stillSince = nil
        }
    }

    /// 다른 앱이 소리를 내는지 (영상·음악) — 녹음기가 1초마다 확인
    func pollOtherAudio() {
        otherAudio = AVAudioSession.sharedInstance().isOtherAudioPlaying
    }

    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        Task { @MainActor in self.inCall = self.calls.calls.contains { !$0.hasEnded } }
    }
}
#endif
