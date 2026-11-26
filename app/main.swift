import SwiftUI
import AppKit
import Combine

@MainActor
final class BatteryViewModel: ObservableObject {
    @Published var driver = DriverStatus()
    @Published var battery = BatteryTelemetry()
    @Published var isBusy = false
    @Published var cooldownRemaining: Int = 0
    @Published var pendingHighBatteryConfirm = false
    @Published var showDiagnostics = true
    @Published var launchAtLogin: Bool = false

    var onStatusChanged: (() -> Void)?

    private let client = AcerBatteryDriverClient()
    private let workQueue = DispatchQueue(label: "com.tomisaputra.AcerBatteryLimit.wmi", qos: .userInitiated)
    private var timer: Timer?
    private var cooldownTimer: Timer?

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.tomisaputra.AcerBatteryLimit.plist")
    }

    var canToggle: Bool {
        driver.driverConnected
            && driver.protocolMatched
            && driver.wmidFound
            && driver.supported
            && !driver.calibrationEnabled
            && !isBusy
            && cooldownRemaining == 0
    }

    init() {
        self.launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)
        refreshAll()

        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshBatteryOnly()
            }
        }
    }

    deinit {
        timer?.invalidate()
        cooldownTimer?.invalidate()
    }

    func refreshBatteryOnly() {
        battery = BatteryReader.read()
        onStatusChanged?()
    }

    func refreshAll() {
        battery = BatteryReader.read()
        launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)
        let prevSet = driver.rawSetHex
        let driverClient = self.client
        workQueue.async { [weak self] in
            let st = driverClient.getStatus(previousSetHex: prevSet)
            DispatchQueue.main.async {
                guard let self else { return }
                self.driver = st
                self.battery = BatteryReader.read()
                self.onStatusChanged?()
            }
        }
    }

    func requestToggle(_ enable: Bool) {
        guard canToggle else { return }
        if enable && battery.hasCapacityAnomaly {
            // Circuit breaker: refuse to enable while EC MaxCapacity == 0
            driver.errorMessage = "Diblokir demi keamanan: MaxCapacity terbaca 0 mAh."
            return
        }
        if enable, let pct = battery.percentage, pct > 80 {
            pendingHighBatteryConfirm = true
            return
        }
        pendingHighBatteryConfirm = false
        executeSetLimit80(enable)
    }

    func confirmHighBatteryEnable() {
        pendingHighBatteryConfirm = false
        executeSetLimit80(true)
    }

    func cancelHighBatteryEnable() {
        pendingHighBatteryConfirm = false
    }

    private func executeSetLimit80(_ enable: Bool) {
        guard !isBusy else { return }
        isBusy = true
        let prevSet = driver.rawSetHex
        let driverClient = self.client

        workQueue.async { [weak self] in
            let (updated, _) = driverClient.setHealthMode(enable: enable, previousSetHex: prevSet)
            DispatchQueue.main.async {
                guard let self else { return }
                self.driver = updated
                self.battery = BatteryReader.read()
                self.isBusy = false
                if !updated.skippedNoOp {
                    self.startCooldown(seconds: 3)
                }
                self.onStatusChanged?()
            }
        }
    }

    private func startCooldown(seconds: Int) {
        cooldownTimer?.invalidate()
        cooldownRemaining = seconds
        cooldownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] t in
            Task { @MainActor in
                guard let self else {
                    t.invalidate()
                    return
                }
                if self.cooldownRemaining > 1 {
                    self.cooldownRemaining -= 1
                } else {
                    self.cooldownRemaining = 0
                    t.invalidate()
                }
            }
        }
    }

    func toggleLaunchAtLogin(_ enable: Bool) {
        let url = launchAgentURL
        if enable {
            let exePath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
            let plist: [String: Any] = [
                "Label": "com.tomisaputra.AcerBatteryLimit",
                "ProgramArguments": [exePath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: url)
                launchAtLogin = true
            } catch {
                launchAtLogin = false
            }
        } else {
            try? FileManager.default.removeItem(at: url)
            launchAtLogin = false
        }
    }
}

struct BatteryPopoverView: View {
    @ObservedObject var vm: BatteryViewModel

    private var statusColor: Color {
        if !vm.driver.driverConnected || !vm.driver.protocolMatched || vm.battery.hasCapacityAnomaly {
            return .orange
        }
        return vm.driver.enabled ? .green : .blue
    }

    private var batteryBarColor: Color {
        guard let pct = vm.battery.percentage else { return .orange }
        if pct <= 20 && !vm.battery.isPluggedIn { return .red }
        if vm.driver.driverConnected && vm.driver.enabled { return .green }
        return .accentColor
    }

    private var voltageString: String {
        vm.battery.voltageMv > 0
            ? String(format: "%.2f V", Double(vm.battery.voltageMv) / 1000.0)
            : "—"
    }

    private var amperageString: String {
        let ma = vm.battery.amperageMa
        return ma >= 0 ? "+\(ma) mA" : "\(ma) mA"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Acer Battery Limit")
                        .font(.headline)
                    Text("Nitro 5 · WMI v1.1.0 (Safety-First)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(vm.driver.driverConnected && vm.driver.protocolMatched ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(vm.driver.driverConnected
                         ? (vm.driver.protocolMatched ? "Driver Aktif" : "Versi Lama")
                         : "Belum Aktif")
                        .font(.caption2.weight(.medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }

            Divider()

            // Battery live summary + EC health telemetry
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(vm.battery.percentage.map { "\($0)%" } ?? "—")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(vm.battery.statusText)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.primary)
                        if let mins = vm.battery.timeRemainingMinutes {
                            let h = mins / 60
                            let m = mins % 60
                            Text(h > 0 ? "Estimasi \(h)j \(m)m" : "Estimasi \(m) menit")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        } else if vm.driver.driverConnected && vm.driver.enabled && vm.battery.isPluggedIn && !vm.battery.isCharging && vm.battery.percentage != nil {
                            Text("Dilindungi di batas 80%")
                                .font(.caption2)
                                .foregroundColor(.green)
                        }
                    }
                }

                GeometryReader { geo in
                    let pct = CGFloat(vm.battery.percentage ?? 0) / 100.0
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.primary.opacity(0.1))
                        RoundedRectangle(cornerRadius: 5)
                            .fill(batteryBarColor)
                            .frame(width: max(4, geo.size.width * pct))
                        Rectangle()
                            .fill(Color.primary.opacity(0.45))
                            .frame(width: 1.5, height: 14)
                            .offset(x: geo.size.width * 0.80)
                    }
                }
                .frame(height: 10)

                // Live EC telemetry strip
                HStack {
                    Text("Kapasitas: \(vm.battery.currentCapacity)/\(vm.battery.maxCapacity) mAh")
                    Spacer()
                    Text("\(voltageString) · \(amperageString)")
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(vm.battery.hasCapacityAnomaly ? .orange : .secondary)
            }
            .padding(10)
            .background(Color.primary.opacity(0.04))
            .cornerRadius(10)

            // Anomaly circuit-breaker banner
            if vm.battery.hasCapacityAnomaly {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundColor(.orange)
                        .font(.caption)
                    Text("Peringatan: MaxCapacity terbaca 0 mAh di EC. Aktivasi 80% dikunci demi keamanan; matikan ke OFF bila masih aktif.")
                        .font(.caption2)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.16))
                .cornerRadius(8)
            }

            // Main 80% Limit Toggle
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Batas Pengisian 80%")
                            .font(.subheadline.weight(.semibold))
                        if vm.isBusy {
                            Text("Mengirim perintah ke EC (jeda aman 250ms)...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else if vm.cooldownRemaining > 0 {
                            Text("Jeda pengaman EC: \(vm.cooldownRemaining) dtk...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text(
                                vm.driver.driverConnected && vm.driver.protocolMatched
                                ? (vm.driver.enabled
                                   ? "Mode Awet aktif — berhenti cas di 80%"
                                   : "Mode Normal — isi penuh hingga 100%")
                                : "Pasang AcerBatteryLimit.kext v1.1.0 di OpenCore"
                            )
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { vm.driver.enabled },
                        set: { newVal in vm.requestToggle(newVal) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!vm.canToggle || (vm.battery.hasCapacityAnomaly && !vm.driver.enabled))
                }

                // Inline confirmation when battery > 80%
                if vm.pendingHighBatteryConfirm {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Baterai saat ini di atas 80% (\(vm.battery.percentage ?? 0)%). Disarankan aktifkan saat baterai ≤ 80% agar pengisian langsung terpantau berhenti di 80%.")
                            .font(.caption2)
                            .foregroundColor(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Batal") {
                                vm.cancelHighBatteryEnable()
                            }
                            .controlSize(.small)
                            Button("Tetap Aktifkan") {
                                vm.confirmHighBatteryEnable()
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.14))
                    .cornerRadius(6)
                }

                if let err = vm.driver.errorMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                            .font(.caption)
                        Text(err)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.1))
                    .cornerRadius(6)
                }
            }
            .padding(10)
            .background(statusColor.opacity(0.08))
            .cornerRadius(10)

            // Preference (no auto-write on wake!)
            Toggle(isOn: Binding(
                get: { vm.launchAtLogin },
                set: { vm.toggleLaunchAtLogin($0) }
            )) {
                Text("Buka otomatis saat Login (hanya pantau, tanpa auto-tulis EC)")
                    .font(.caption2)
            }
            .toggleStyle(.checkbox)
            .padding(.horizontal, 2)

            // Diagnostics disclosure
            DisclosureGroup("Info Teknis WMI & EC", isExpanded: $vm.showDiagnostics) {
                VStack(alignment: .leading, spacing: 4) {
                    diagRow("Protokol Kext", String(format: "0x%04X", vm.driver.protocolVersion))
                    diagRow("ACPI WMID", vm.driver.wmidFound ? "Terdeteksi (WMBE)" : "Tidak ditemukan")
                    diagRow("Health Supported", vm.driver.supported ? "Ya" : "Tidak / Belum terbaca")
                    diagRow("Health Mode (80%)", vm.driver.enabled ? "Aktif" : "Nonaktif")
                    diagRow("Calibration Mode", vm.driver.calibrationEnabled ? "Aktif" : "Nonaktif")
                    diagRow("Raw BEGB (0x14)", vm.driver.rawStatusHex)
                    diagRow("Raw BESB (0x15)", vm.driver.rawSetHex)
                    diagRow("Firmware uReturn", String(format: "0x%02X", vm.driver.firmwareReturn))
                    diagRow("Design / Max Cap", "\(vm.battery.designCapacity) / \(vm.battery.maxCapacity) mAh")
                }
                .padding(.top, 4)
            }
            .font(.caption)
            .foregroundColor(.secondary)

            Divider()

            // Footer
            HStack {
                Button {
                    vm.refreshAll()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(vm.isBusy)

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text("Keluar")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 325)
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.primary)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var viewModel: BatteryViewModel!
    private var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        viewModel = BatteryViewModel()
        viewModel.onStatusChanged = { [weak self] in
            self?.updateStatusIcon()
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let hosting = NSHostingController(rootView: BatteryPopoverView(vm: viewModel))
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = .preferredContentSize
        }
        popover.contentViewController = hosting

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        updateStatusIcon()

        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if let pop = self?.popover, pop.isShown {
                pop.performClose(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }

        let symbolName: String
        let suffix: String
        if viewModel.battery.hasCapacityAnomaly {
            symbolName = "exclamationmark.triangle"
            suffix = ""
        } else if !viewModel.driver.driverConnected || !viewModel.driver.protocolMatched {
            symbolName = "battery.50percent"
            suffix = ""
        } else if viewModel.driver.enabled {
            symbolName = "battery.75percent"
            suffix = " 80%"
        } else {
            symbolName = "battery.100percent"
            suffix = ""
        }

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Acer Battery Limit") {
            img.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
        }
        button.title = suffix

        let pctText = viewModel.battery.percentage.map { "\($0)%" } ?? "—"
        button.toolTip = viewModel.driver.driverConnected
            ? (viewModel.driver.enabled
               ? "Acer Battery Limit: Aktif (80%) · Baterai \(pctText)"
               : "Acer Battery Limit: Nonaktif (100%) · Baterai \(pctText)")
            : "Acer Battery Limit: Driver belum aktif"
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            viewModel.refreshAll()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

@main
struct AcerBatteryLimitAppMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
