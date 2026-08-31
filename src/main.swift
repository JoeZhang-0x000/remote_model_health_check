import AppKit
import Foundation
import UserNotifications

private enum DotEnv {
    static func load() -> [String: String] {
        let environment = ProcessInfo.processInfo.environment
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        var candidates: [URL] = []

        if let explicitPath = environment["REMOTE_MODEL_HEALTH_CHECK_ENV"], !explicitPath.isEmpty {
            candidates.append(URL(fileURLWithPath: expandHome(explicitPath)))
        }

        if Bundle.main.bundleURL.pathExtension == "app" {
            candidates.append(Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".env"))
        }

        candidates.append(URL(fileURLWithPath: fileManager.currentDirectoryPath).appendingPathComponent(".env"))
        candidates.append(home.appendingPathComponent(".config/remote_model_health_check/.env"))

        var values: [String: String] = [:]
        if let envURL = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }),
           let contents = try? String(contentsOf: envURL, encoding: .utf8) {
            for rawLine in contents.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty, !line.hasPrefix("#"), let separator = line.firstIndex(of: "=") else { continue }
                let key = line[..<separator].trimmingCharacters(in: .whitespaces)
                var value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
                if value.count >= 2,
                   (value.hasPrefix("\"") && value.hasSuffix("\"") || value.hasPrefix("'") && value.hasSuffix("'")) {
                    value.removeFirst()
                    value.removeLast()
                }
                if !key.isEmpty {
                    values[key] = value
                }
            }
        }

        for (key, value) in environment {
            values[key] = value
        }
        return values
    }

    static func expandHome(_ path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path == "~" ? home : home + String(path.dropFirst())
    }
}

private struct MonitorConfig {
    let serviceName: String
    let healthScheme: String
    let healthHost: String
    let healthPort: Int
    let healthPath: String
    let dashboardPath: String
    let remoteSSHHost: String
    let remoteSSHPort: Int
    let remoteSSHUser: String
    let controlKeyPath: String
    let tunnelEnabled: Bool
    let tunnelLocalHost: String
    let tunnelLocalPort: Int
    let tunnelRemoteHost: String
    let tunnelRemotePort: Int
    let tunnelSSHHost: String
    let tunnelSSHPort: Int
    let tunnelSSHUser: String
    let tunnelKeyPath: String
    let tunnelControlPath: String

    static func load() -> MonitorConfig {
        let env = DotEnv.load()
        func value(_ key: String, default defaultValue: String) -> String {
            guard let configured = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !configured.isEmpty else {
                return defaultValue
            }
            return configured
        }
        func path(_ key: String, default defaultValue: String) -> String {
            let configured = value(key, default: defaultValue)
            return configured.hasPrefix("/") ? configured : "/" + configured
        }
        func boolean(_ key: String, default defaultValue: Bool) -> Bool {
            guard let configured = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
                return defaultValue
            }
            switch configured {
            case "1", "true", "yes", "on": return true
            case "0", "false", "no", "off": return false
            default: return defaultValue
            }
        }

        let healthHost = value("HEALTH_HOST", default: "127.0.0.1")
        let healthPort = Int(value("HEALTH_PORT", default: "8080")) ?? 8080
        let remoteSSHHost = value("REMOTE_SSH_HOST", default: "")
        let remoteSSHPort = Int(value("REMOTE_SSH_PORT", default: "22")) ?? 22
        let remoteSSHUser = value("REMOTE_SSH_USER", default: "root")
        let tunnelLocalHost = value("TUNNEL_LOCAL_HOST", default: healthHost)
        let tunnelLocalPort = Int(value("TUNNEL_LOCAL_PORT", default: String(healthPort))) ?? healthPort

        return MonitorConfig(
            serviceName: value("SERVICE_NAME", default: "Remote Service"),
            healthScheme: value("HEALTH_SCHEME", default: "http"),
            healthHost: healthHost,
            healthPort: healthPort,
            healthPath: path("HEALTH_PATH", default: "/health"),
            dashboardPath: path("DASHBOARD_PATH", default: "/"),
            remoteSSHHost: remoteSSHHost,
            remoteSSHPort: remoteSSHPort,
            remoteSSHUser: remoteSSHUser,
            controlKeyPath: DotEnv.expandHome(value("CONTROL_KEY_PATH", default: "")),
            tunnelEnabled: boolean("TUNNEL_ENABLED", default: false),
            tunnelLocalHost: tunnelLocalHost,
            tunnelLocalPort: tunnelLocalPort,
            tunnelRemoteHost: value("TUNNEL_REMOTE_HOST", default: "127.0.0.1"),
            tunnelRemotePort: Int(value("TUNNEL_REMOTE_PORT", default: String(healthPort))) ?? healthPort,
            tunnelSSHHost: value("TUNNEL_SSH_HOST", default: remoteSSHHost),
            tunnelSSHPort: Int(value("TUNNEL_SSH_PORT", default: String(remoteSSHPort))) ?? remoteSSHPort,
            tunnelSSHUser: value("TUNNEL_SSH_USER", default: remoteSSHUser),
            tunnelKeyPath: DotEnv.expandHome(value("TUNNEL_KEY_PATH", default: "")),
            tunnelControlPath: DotEnv.expandHome(value(
                "TUNNEL_CONTROL_PATH",
                default: "~/.ssh/remote_model_health_check_\(tunnelLocalPort).sock"
            ))
        )
    }

    var healthURL: URL {
        makeURL(path: healthPath)
    }

    var dashboardURL: URL {
        makeURL(path: dashboardPath)
    }

    var healthDisplay: String {
        "\(healthScheme)://\(healthHost):\(healthPort)\(healthPath)"
    }

    var remoteControlIsConfigured: Bool {
        !remoteSSHHost.isEmpty && !controlKeyPath.isEmpty
    }

    var remoteTarget: String {
        "\(remoteSSHUser)@\(remoteSSHHost)"
    }

    var managedTunnelIsConfigured: Bool {
        tunnelEnabled && !tunnelSSHHost.isEmpty && !tunnelKeyPath.isEmpty
    }

    var tunnelTarget: String {
        "\(tunnelSSHUser)@\(tunnelSSHHost)"
    }

    var tunnelForward: String {
        "\(tunnelLocalHost):\(tunnelLocalPort):\(tunnelRemoteHost):\(tunnelRemotePort)"
    }

    private func makeURL(path: String) -> URL {
        var components = URLComponents()
        components.scheme = healthScheme
        components.host = healthHost
        components.port = healthPort
        components.path = path
        return components.url ?? URL(string: "http://127.0.0.1:8080/health")!
    }
}

private enum MonitorState {
    case checking
    case healthy
    case warning
    case unhealthy
    case stopped
}

private final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let config = MonitorConfig.load()
    private let intervalDefaultsKey = "remoteModelHealthCheck.intervalSeconds"
    private let expectedStoppedDefaultsKey = "remoteModelHealthCheck.serviceIntentionallyStopped"
    private let intervalOptions: [(String, TimeInterval)] = [
        ("15 秒", 15),
        ("30 秒", 30),
        ("1 分钟", 60),
        ("5 分钟", 300),
        ("15 分钟", 900)
    ]

    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var detailMenuItem: NSMenuItem!
    private var lastCheckMenuItem: NSMenuItem!
    private var intervalParentItem: NSMenuItem!
    private var startServiceMenuItem: NSMenuItem!
    private var stopServiceMenuItem: NSMenuItem!
    private var tunnelStatusMenuItem: NSMenuItem!
    private var reconnectTunnelMenuItem: NSMenuItem!
    private var timer: Timer?
    private var tunnelProcess: Process?
    private var tunnelOutputPipe: Pipe?
    private var tunnelRestartWorkItem: DispatchWorkItem?
    private var tunnelGeneration = 0
    private var isTerminating = false
    private var isChecking = false
    private var isControlActionRunning = false
    private var isServiceIntentionallyStopped = false
    private var consecutiveFailures = 0
    private var isInFailureIncident = false
    private var currentState: MonitorState = .checking
    private var currentInterval: TimeInterval = 60
    private var logURL: URL!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureLogging()
        configureNotifications()
        loadPreferences()
        buildStatusMenu()
        startManagedTunnelIfNeeded()
        scheduleChecks()
        log("监控程序启动，检查地址：\(config.healthDisplay)，检查间隔：\(formatInterval(currentInterval))")
        if config.remoteControlIsConfigured {
            synchronizeRemoteServiceState()
        } else {
            log("未配置远程控制，仅启用健康检查")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.checkNow() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        timer?.invalidate()
        stopManagedTunnel()
        log("监控程序退出")
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    private func configureLogging() {
        let logsDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        logURL = logsDirectory.appendingPathComponent("RemoteModelHealthCheck.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
    }

    private func configureNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            if let error {
                self?.log("通知授权失败：\(error.localizedDescription)")
            } else {
                self?.log(granted ? "通知权限已启用" : "通知权限未启用")
            }
        }
    }

    private func loadPreferences() {
        let saved = UserDefaults.standard.double(forKey: intervalDefaultsKey)
        if intervalOptions.contains(where: { $0.1 == saved }) {
            currentInterval = saved
        } else {
            currentInterval = 60
            UserDefaults.standard.set(currentInterval, forKey: intervalDefaultsKey)
        }
        isServiceIntentionallyStopped = UserDefaults.standard.bool(forKey: expectedStoppedDefaultsKey)
    }

    private func buildStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        setStatusIcon(symbol: "clock.badge.questionmark", color: .systemOrange, help: "\(config.serviceName)：等待检查")

        let menu = NSMenu()

        statusMenuItem = NSMenuItem(title: "\(config.serviceName)：等待首次检查", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        detailMenuItem = NSMenuItem(title: "地址：\(config.healthDisplay)", action: nil, keyEquivalent: "")
        detailMenuItem.isEnabled = false
        menu.addItem(detailMenuItem)

        lastCheckMenuItem = NSMenuItem(title: "上次检查：尚未检查", action: nil, keyEquivalent: "")
        lastCheckMenuItem.isEnabled = false
        menu.addItem(lastCheckMenuItem)

        menu.addItem(.separator())

        let checkItem = NSMenuItem(title: "立即检查", action: #selector(checkNowFromMenu), keyEquivalent: "r")
        checkItem.target = self
        menu.addItem(checkItem)

        intervalParentItem = NSMenuItem(title: "检查间隔：\(formatInterval(currentInterval))", action: nil, keyEquivalent: "")
        intervalParentItem.submenu = makeIntervalMenu()
        menu.addItem(intervalParentItem)

        let testNotificationItem = NSMenuItem(title: "发送测试通知", action: #selector(sendTestNotification), keyEquivalent: "")
        testNotificationItem.target = self
        menu.addItem(testNotificationItem)

        menu.addItem(.separator())

        let tunnelTitle = config.tunnelEnabled ? "SSH 隧道：等待启动" : "SSH 隧道：未启用"
        tunnelStatusMenuItem = NSMenuItem(title: tunnelTitle, action: nil, keyEquivalent: "")
        tunnelStatusMenuItem.isEnabled = false
        menu.addItem(tunnelStatusMenuItem)

        reconnectTunnelMenuItem = NSMenuItem(title: "重新连接 SSH 隧道", action: #selector(reconnectManagedTunnel), keyEquivalent: "t")
        reconnectTunnelMenuItem.target = self
        reconnectTunnelMenuItem.isEnabled = config.managedTunnelIsConfigured
        menu.addItem(reconnectTunnelMenuItem)

        menu.addItem(.separator())

        startServiceMenuItem = NSMenuItem(title: "启动远程服务", action: #selector(startRemoteService), keyEquivalent: "s")
        startServiceMenuItem.target = self
        menu.addItem(startServiceMenuItem)

        stopServiceMenuItem = NSMenuItem(title: "停止远程服务…", action: #selector(confirmAndStopRemoteService), keyEquivalent: "")
        stopServiceMenuItem.target = self
        menu.addItem(stopServiceMenuItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "打开服务", action: #selector(openDashboard), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let logItem = NSMenuItem(title: "打开监控日志", action: #selector(openLog), keyEquivalent: "l")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出监控", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        updateControlMenuState()
    }

    private func makeIntervalMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, seconds) in intervalOptions {
            let item = NSMenuItem(title: title, action: #selector(changeInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = seconds == currentInterval ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    private func startManagedTunnelIfNeeded() {
        guard config.tunnelEnabled else {
            tunnelStatusMenuItem?.title = "SSH 隧道：未启用"
            return
        }
        guard config.managedTunnelIsConfigured else {
            tunnelStatusMenuItem?.title = "SSH 隧道：配置不完整"
            reconnectTunnelMenuItem?.isEnabled = false
            log("SSH 隧道已启用，但缺少 TUNNEL_SSH_HOST 或 TUNNEL_KEY_PATH")
            return
        }
        startManagedTunnel()
    }

    private func startManagedTunnel() {
        guard !isTerminating, config.managedTunnelIsConfigured else { return }
        guard tunnelProcess?.isRunning != true else { return }

        tunnelRestartWorkItem?.cancel()
        tunnelRestartWorkItem = nil
        terminateStaleControlledTunnel()
        tunnelGeneration += 1
        let generation = tunnelGeneration

        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = [
            "-NT",
            "-i", config.tunnelKeyPath,
            "-p", String(config.tunnelSSHPort),
            "-o", "IdentitiesOnly=yes",
            "-o", "BatchMode=yes",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=30",
            "-o", "ServerAliveCountMax=3",
            "-o", "ConnectTimeout=10",
            "-o", "StrictHostKeyChecking=yes",
            "-o", "LogLevel=ERROR",
            "-o", "ControlMaster=yes",
            "-o", "ControlPath=\(config.tunnelControlPath)",
            "-o", "ControlPersist=no",
            "-L", config.tunnelForward,
            config.tunnelTarget
        ]
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty,
                  let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !output.isEmpty else { return }
            DispatchQueue.main.async {
                self?.log("SSH 隧道：\(output)")
            }
        }

        process.terminationHandler = { [weak self] endedProcess in
            DispatchQueue.main.async {
                self?.managedTunnelDidTerminate(endedProcess, generation: generation)
            }
        }

        tunnelProcess = process
        tunnelOutputPipe = outputPipe
        tunnelStatusMenuItem?.title = "SSH 隧道：连接中…"
        log("正在启动 SSH 隧道：\(config.tunnelForward) → \(config.tunnelTarget)")

        do {
            try process.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak process] in
                guard let self, let process,
                      generation == self.tunnelGeneration,
                      process.isRunning else { return }
                self.tunnelStatusMenuItem?.title = "SSH 隧道：运行中"
                self.log("SSH 隧道已启动，PID \(process.processIdentifier)")
                self.checkNow()
            }
        } catch {
            tunnelProcess = nil
            outputPipe.fileHandleForReading.readabilityHandler = nil
            tunnelOutputPipe = nil
            tunnelStatusMenuItem?.title = "SSH 隧道：启动失败"
            log("SSH 隧道启动失败：\(error.localizedDescription)")
            scheduleTunnelRestart(after: 5)
        }
    }

    private func managedTunnelDidTerminate(_ process: Process, generation: Int) {
        guard generation == tunnelGeneration else { return }
        tunnelOutputPipe?.fileHandleForReading.readabilityHandler = nil
        tunnelOutputPipe = nil
        tunnelProcess = nil
        try? FileManager.default.removeItem(atPath: config.tunnelControlPath)

        guard !isTerminating else { return }
        tunnelStatusMenuItem?.title = "SSH 隧道：已断开，等待重连"
        log("SSH 隧道退出，状态码 \(process.terminationStatus)；5 秒后重连")
        scheduleTunnelRestart(after: 5)
    }

    private func scheduleTunnelRestart(after delay: TimeInterval) {
        guard !isTerminating, config.managedTunnelIsConfigured else { return }
        tunnelRestartWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.startManagedTunnel()
        }
        tunnelRestartWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func terminateStaleControlledTunnel() {
        let fileManager = FileManager.default
        let controlURL = URL(fileURLWithPath: config.tunnelControlPath)
        try? fileManager.createDirectory(
            at: controlURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard fileManager.fileExists(atPath: config.tunnelControlPath) else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = [
            "-S", config.tunnelControlPath,
            "-O", "exit",
            "-p", String(config.tunnelSSHPort),
            config.tunnelTarget
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                log("已关闭上一个托盘实例遗留的 SSH 隧道")
            }
        } catch {
            log("清理遗留 SSH 隧道失败：\(error.localizedDescription)")
        }
        try? fileManager.removeItem(atPath: config.tunnelControlPath)
    }

    private func stopManagedTunnel() {
        tunnelRestartWorkItem?.cancel()
        tunnelRestartWorkItem = nil
        tunnelGeneration += 1
        tunnelOutputPipe?.fileHandleForReading.readabilityHandler = nil
        tunnelOutputPipe = nil

        let process = tunnelProcess
        tunnelProcess = nil
        if process?.isRunning == true {
            process?.terminate()
        }
    }

    @objc private func reconnectManagedTunnel() {
        guard config.managedTunnelIsConfigured else { return }
        log("用户请求重新连接 SSH 隧道")
        tunnelStatusMenuItem?.title = "SSH 隧道：正在重连…"
        stopManagedTunnel()
        scheduleTunnelRestart(after: 0.5)
    }

    private func scheduleChecks() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: currentInterval, repeats: true) { [weak self] _ in
            self?.checkNow()
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    @objc private func checkNowFromMenu() {
        checkNow()
    }

    private func checkNow() {
        guard !isServiceIntentionallyStopped else {
            showIntentionallyStoppedState()
            return
        }
        guard !isChecking else { return }
        isChecking = true
        currentState = .checking
        statusMenuItem.title = "\(config.serviceName)：检查中…"
        setStatusIcon(symbol: "arrow.triangle.2.circlepath", color: .systemBlue, help: "\(config.serviceName)：检查中")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)

        var request = URLRequest(url: config.healthURL)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let startedAt = Date()
        session.dataTask(with: request) { [weak self] data, response, error in
            let elapsed = Date().timeIntervalSince(startedAt)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false
                session.finishTasksAndInvalidate()

                if let error {
                    self.handleFailure("连接失败：\(error.localizedDescription)")
                    return
                }

                guard let httpResponse = response as? HTTPURLResponse else {
                    self.handleFailure("未收到有效的 HTTP 响应")
                    return
                }

                guard httpResponse.statusCode == 200 else {
                    self.handleFailure("HTTP 状态码：\(httpResponse.statusCode)")
                    return
                }

                guard let data,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (object["status"] as? String)?.lowercased() == "ok" else {
                    self.handleFailure("健康接口响应格式异常")
                    return
                }

                self.handleSuccess(elapsed: elapsed)
            }
        }.resume()
    }

    private func handleSuccess(elapsed: TimeInterval) {
        guard !isServiceIntentionallyStopped else {
            showIntentionallyStoppedState()
            return
        }
        let wasUnhealthy = isInFailureIncident
        consecutiveFailures = 0
        isInFailureIncident = false
        currentState = .healthy

        statusMenuItem.title = "\(config.serviceName)：运行正常"
        detailMenuItem.title = String(format: "响应：%.0f ms · %@", elapsed * 1000, config.healthDisplay)
        lastCheckMenuItem.title = "上次检查：\(formatDate(Date()))"
        setStatusIcon(symbol: "checkmark.circle.fill", color: .systemGreen, help: "\(config.serviceName)：运行正常")
        log(String(format: "检查成功，响应 %.0f ms", elapsed * 1000))

        if wasUnhealthy {
            notify(title: "\(config.serviceName) 已恢复", body: "健康检查已恢复正常。")
        }
    }

    private func handleFailure(_ reason: String) {
        guard !isServiceIntentionallyStopped else {
            showIntentionallyStoppedState()
            return
        }
        consecutiveFailures += 1
        lastCheckMenuItem.title = "上次检查：\(formatDate(Date()))"
        detailMenuItem.title = reason
        log("检查失败（\(consecutiveFailures)）：\(reason)")

        if consecutiveFailures >= 2 {
            let shouldNotify = !isInFailureIncident
            isInFailureIncident = true
            currentState = .unhealthy
            statusMenuItem.title = "\(config.serviceName)：异常"
            setStatusIcon(symbol: "exclamationmark.triangle.fill", color: .systemRed, help: "\(config.serviceName)：异常")
            if shouldNotify {
                notify(title: "\(config.serviceName) 服务异常", body: reason)
            }
        } else {
            currentState = .warning
            statusMenuItem.title = "\(config.serviceName)：首次检查失败，等待确认"
            setStatusIcon(symbol: "exclamationmark.circle.fill", color: .systemOrange, help: "\(config.serviceName)：疑似异常")
        }
    }

    private func setStatusIcon(symbol: String, color: NSColor, help: String) {
        guard let button = statusItem?.button else { return }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        button.image?.isTemplate = true
        button.contentTintColor = color
        button.toolTip = help
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "remote-model-health-check-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            if let error {
                self?.log("发送通知失败：\(error.localizedDescription)")
            }
        }
    }

    @objc private func changeInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        currentInterval = seconds
        UserDefaults.standard.set(seconds, forKey: intervalDefaultsKey)
        intervalParentItem.title = "检查间隔：\(formatInterval(seconds))"
        intervalParentItem.submenu = makeIntervalMenu()
        scheduleChecks()
        log("检查间隔改为：\(formatInterval(seconds))")
        checkNow()
    }

    private func synchronizeRemoteServiceState() {
        statusMenuItem.title = "\(config.serviceName)：读取远程状态…"
        runRemoteControl("status") { [weak self] exitCode, output in
            guard let self else { return }
            if exitCode == 0 && output.contains("running") {
                self.setIntentionallyStopped(false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    self?.checkNow()
                }
            } else if output.contains("stopped") {
                self.setIntentionallyStopped(true)
                self.showIntentionallyStoppedState()
            } else {
                self.log("读取远程状态失败（\(exitCode)）：\(output)")
                if self.isServiceIntentionallyStopped {
                    self.showIntentionallyStoppedState()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        self?.checkNow()
                    }
                }
            }
        }
    }

    @objc private func startRemoteService() {
        guard !isControlActionRunning else { return }
        isControlActionRunning = true
        updateControlMenuState()
        statusMenuItem.title = "\(config.serviceName)：正在启动远程服务…"
        detailMenuItem.title = "正在通过受限 SSH 控制通道启动"
        setStatusIcon(symbol: "arrow.triangle.2.circlepath", color: .systemBlue, help: "\(config.serviceName)：正在启动")
        log("请求启动远程服务")

        runRemoteControl("start") { [weak self] exitCode, output in
            guard let self else { return }
            self.isControlActionRunning = false
            if exitCode == 0 {
                self.setIntentionallyStopped(false)
                self.consecutiveFailures = 0
                self.isInFailureIncident = false
                self.statusMenuItem.title = "\(self.config.serviceName)：已发送启动命令"
                self.detailMenuItem.title = "等待服务健康检查"
                self.log("远程启动命令成功：\(output)")
                self.notify(title: "\(self.config.serviceName) 正在启动", body: "远程服务启动命令已成功执行。")
                for delay in [2.0, 5.0, 10.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.checkNow()
                    }
                }
            } else {
                self.detailMenuItem.title = "启动失败：\(output)"
                self.statusMenuItem.title = "\(self.config.serviceName)：启动失败"
                self.setStatusIcon(symbol: "xmark.circle.fill", color: .systemRed, help: "\(self.config.serviceName)：启动失败")
                self.log("远程启动失败（\(exitCode)）：\(output)")
                self.notify(title: "\(self.config.serviceName) 启动失败", body: output)
            }
            self.updateControlMenuState()
        }
    }

    @objc private func confirmAndStopRemoteService() {
        guard !isControlActionRunning else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "停止远程 \(config.serviceName)？"
        alert.informativeText = "这会执行服务器端受限控制脚本中的 stop 操作。可随时从菜单栏重新启动。"
        alert.addButton(withTitle: "停止服务")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        stopRemoteService()
    }

    private func stopRemoteService() {
        isControlActionRunning = true
        updateControlMenuState()
        statusMenuItem.title = "\(config.serviceName)：正在停止远程服务…"
        detailMenuItem.title = "正在安全停止容器"
        setStatusIcon(symbol: "stop.circle.fill", color: .systemOrange, help: "\(config.serviceName)：正在停止")
        log("请求停止远程服务")

        runRemoteControl("stop") { [weak self] exitCode, output in
            guard let self else { return }
            self.isControlActionRunning = false
            if exitCode == 0 {
                self.setIntentionallyStopped(true)
                self.consecutiveFailures = 0
                self.isInFailureIncident = false
                self.showIntentionallyStoppedState()
                self.log("远程停止命令成功：\(output)")
                self.notify(title: "\(self.config.serviceName) 已停止", body: "远程服务已按你的操作安全停止。")
            } else {
                self.detailMenuItem.title = "停止失败：\(output)"
                self.log("远程停止失败（\(exitCode)）：\(output)")
                self.notify(title: "\(self.config.serviceName) 停止失败", body: output)
            }
            self.updateControlMenuState()
        }
    }

    private func showIntentionallyStoppedState() {
        currentState = .stopped
        statusMenuItem.title = "\(config.serviceName)：已手动停止"
        detailMenuItem.title = "监控已静默，点击“启动远程服务”恢复"
        lastCheckMenuItem.title = "状态更新：\(formatDate(Date()))"
        setStatusIcon(symbol: "stop.circle.fill", color: .systemGray, help: "\(config.serviceName)：已手动停止")
        updateControlMenuState()
    }

    private func setIntentionallyStopped(_ stopped: Bool) {
        isServiceIntentionallyStopped = stopped
        UserDefaults.standard.set(stopped, forKey: expectedStoppedDefaultsKey)
        updateControlMenuState()
    }

    private func updateControlMenuState() {
        startServiceMenuItem?.isEnabled = config.remoteControlIsConfigured && !isControlActionRunning
        stopServiceMenuItem?.isEnabled = config.remoteControlIsConfigured && !isControlActionRunning && !isServiceIntentionallyStopped
    }

    private func runRemoteControl(_ action: String, completion: @escaping (Int32, String) -> Void) {
        guard config.remoteControlIsConfigured else {
            completion(78, "未在 .env 中配置 REMOTE_SSH_HOST 和 CONTROL_KEY_PATH")
            return
        }
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = [
            "-T",
            "-i", config.controlKeyPath,
            "-p", String(config.remoteSSHPort),
            "-o", "IdentitiesOnly=yes",
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=yes",
            "-o", "ConnectTimeout=10",
            config.remoteTarget,
            action
        ]
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        process.terminationHandler = { process in
            let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知错误"
            DispatchQueue.main.async {
                completion(process.terminationStatus, output)
            }
        }

        do {
            try process.run()
        } catch {
            DispatchQueue.main.async {
                completion(127, error.localizedDescription)
            }
        }
    }

    @objc private func sendTestNotification() {
        notify(title: "\(config.serviceName) 监控测试", body: "系统通知工作正常。")
        log("已发送测试通知")
    }

    @objc private func openDashboard() {
        NSWorkspace.shared.open(config.dashboardURL)
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(logURL)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func formatInterval(_ seconds: TimeInterval) -> String {
        intervalOptions.first(where: { $0.1 == seconds })?.0 ?? "\(Int(seconds)) 秒"
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private func log(_ message: String) {
        guard let logURL else { return }
        let formatter = ISO8601DateFormatter()
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }

        do {
            let handle = try FileHandle(forWritingTo: logURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            // Logging should never interrupt monitoring.
        }
    }
}

let application = NSApplication.shared
private let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
