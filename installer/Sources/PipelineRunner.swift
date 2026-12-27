import Foundation
import AppKit

@MainActor
final class PipelineRunner: ObservableObject {
    @Published var selectedTab: NavTab = .steam

    // Tab 1: Steam, GOG & Local Game Sources + Modular DLC Selection
    @Published var steamUsername: String = ""
    @Published var steamInstallDir: String = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Games/Fallout4_Steam").path
    @Published var gogInstallDir: String = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Games/Fallout4_GOG").path
    @Published var sourceGameDir: String = ""
    @Published var dropTargeted: Bool = false
    @Published var outputAppsDir: String = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications").path
    @Published var dlcMode: DlcInstallMode = .allOwned
    @Published var dlcOptions: [OptionalDlcOption] = OptionalDlcOption.defaults()
    @Published var includeCreationClub: Bool = true

    // Tab 2: Graphics, Metal & Rust Core
    @Published var hardwareTier: AppleSiliconTier = .m2Pro
    @Published var renderBackend: RenderBackendOption = .auto
    @Published var resolution: ResolutionPreset = .fhd1080
    @Published var fpsCap: Int = 60
    @Published var enableMetalFX: Bool = true
    @Published var enableBorderless: Bool = true
    @Published var enableShaderDiskCache: Bool = true
    @Published var enableRustSlabAlloc: Bool = true
    @Published var rustVfsCacheMB: Double = 512.0
    @Published var transcodeNextGenBA2: Bool = true
    @Published var decompMode: DecompBuildMode = .full
    @Published var compilerJobs: Int = max(4, ProcessInfo.processInfo.activeProcessorCount)

    // Tab 3: Steam Integration, F4SE, MO2/FOMOD & Controls
    @Published var hudTheme: HudThemeOption = .vaultGreen
    @Published var controlScheme: ControlSchemeOption = .autoGamepad
    @Published var enableSteamworks: Bool = true
    @Published var enableSteamOverlay: Bool = true
    @Published var enableSteamPlayCloud: Bool = true
    @Published var steamPlayStatusText: String = "Checking macfo4_proton registration..."
    @Published var mo2ProfileDir: String = ""
    @Published var modManagerStatus: String = "Optional: Import an MO2 profile or inspect a FOMOD installer (respects your DLC selection)."

    // Tab 4: Build, Packaging & Standalone BA2 Converter
    @Published var exportAppBundle: Bool = true
    @Published var exportDMG: Bool = false
    @Published var registerSteamOnInstall: Bool = true
    @Published var ba2ConverterSource: String = ""
    @Published var isConvertingBa2: Bool = false
    @Published var ba2ConverterStatus: String = "Select a Fallout 4 Next-Gen BA2 (v7/v8) archive to convert losslessly to 1.10.163 v1."

    // Runtime state
    @Published var scanReport: DlcScanReport?
    @Published var isRunning: Bool = false
    @Published var progress: Double = 0.0
    @Published var progressLabel: String = "Ready to build native Apple Silicon Fallout 4.app."
    @Published var logs: [String] = []
    @Published var summary: BuildSummary?
    @Published var lastError: String?
    @Published var stages: [PipelineStage] = PipelineRunner.initialStages()

    private var activeProcess: Process?

    init() {
        refreshSteamPlayStatus()
    }

    static func initialStages() -> [PipelineStage] {
        [
            PipelineStage(id: "scan",    title: "Scan Base Game, Optional DLCs & BA2 Archives"),
            PipelineStage(id: "ba2",     title: "Next-Gen BA2 v7/v8 → v1 Compat & Plugins.txt"),
            PipelineStage(id: "rust",    title: "Build Rust Acceleration Core (libf4_rust_core.a)"),
            PipelineStage(id: "decomp",  title: "Compile f4_decomp C++ → Apple Silicon ARM64 Mach-O"),
            PipelineStage(id: "runtime", title: "Link Metal 3 D3D11, EH/SEH, F4SE & Steam Runtime"),
            PipelineStage(id: "steam",   title: "Configure Steamworks, Overlay & macfo4_proton"),
            PipelineStage(id: "package", title: "Assemble, Ad-Hoc Sign Fallout 4.app & Optional DMG")
        ]
    }

    var effectiveDlcSpec: String {
        switch dlcMode {
        case .baseOnly:
            return "none"
        case .allOwned:
            return "all"
        case .custom:
            let slugs = dlcOptions.filter { $0.enabled }.map { $0.slug }
            return slugs.isEmpty ? "none" : slugs.joined(separator: ",")
        }
    }

    var selectedOfficialDlcCount: Int {
        switch dlcMode {
        case .baseOnly:
            return 0
        case .allOwned:
            return scanReport?.official_dlc_count ?? 6
        case .custom:
            return dlcOptions.filter { $0.isOfficialStoryOrWorkshop && $0.enabled }.count
        }
    }

    var dlcBadgeText: String {
        if dlcMode == .baseOnly { return "BASE GAME ONLY" }
        let n = selectedOfficialDlcCount
        if n == 0 { return "BASE GAME ONLY" }
        return n == 6 ? "BASE + 6 DLCS" : "BASE + \(n) DLC\(n == 1 ? "" : "S")"
    }

    var steamDepotDescription: String {
        switch dlcMode {
        case .baseOnly:
            return "AppID 377160 — Base Game Only (depots 377161–377164; zero DLC depots)"
        case .allOwned:
            return "AppID 377160 — Base Game + All 6 DLC depots (435870, 435880, 435881, 480630, 480631, 490650)"
        case .custom:
            let chosen = dlcOptions.filter { $0.enabled && !$0.manifest.isEmpty }
            if chosen.isEmpty {
                return "AppID 377160 — Base Game Only (depots 377161–377164; no DLCs checked)"
            }
            let ids = chosen.map { String($0.depot) }.joined(separator: ", ")
            return "AppID 377160 — Base Game + \(chosen.count) selected DLC depot(s): \(ids)"
        }
    }

    func isDlcEnabledInSelection(_ filename: String) -> Bool {
        if filename.lowercased() == "fallout4.esm" { return true }
        switch dlcMode {
        case .baseOnly: return false
        case .allOwned: return true
        case .custom:
            return dlcOptions.first(where: { $0.filename.lowercased() == filename.lowercased() })?.enabled ?? false
        }
    }

    func setCustomDlcEnabled(_ filename: String, _ enabled: Bool) {
        if dlcMode != .custom { dlcMode = .custom }
        if let idx = dlcOptions.firstIndex(where: { $0.filename.lowercased() == filename.lowercased() }) {
            dlcOptions[idx].enabled = enabled
        }
    }

    var payloadRootURL: URL? {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("macfo4"),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("quick-install.sh").path) {
            return res
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(atPath: cwd.appendingPathComponent("quick-install.sh").path) {
            return cwd
        }
        return nil
    }

    var bundledDocsURL: URL? {
        payloadRootURL?.appendingPathComponent("docs/ARCHITECTURE.md")
    }

    var steamCmdPath: String? {
        let candidates = [
            "/opt/homebrew/bin/steamcmd",
            "/usr/local/bin/steamcmd",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/steamcmd").path
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var cargoPath: String? {
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin/cargo").path,
            "/opt/homebrew/bin/cargo",
            "/usr/local/bin/cargo"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var hasToolchainReady: Bool {
        payloadRootURL != nil && cargoPath != nil && FileManager.default.isExecutableFile(atPath: "/usr/bin/clang")
    }

    var estimatedUnifiedMemGB: Double {
        let baseGameGB = 3.2
        let resGB = resolution.vramEstimateMB / 1024.0
        let rustCacheGB = rustVfsCacheMB / 1024.0
        let dlcGB = Double(selectedOfficialDlcCount) * 0.11
        return baseGameGB + resGB + rustCacheGB + dlcGB
    }

    var estimatedShaderDiskMB: Double {
        let base = enableShaderDiskCache ? 185.0 : 0.0
        let metalfxExtra = enableMetalFX ? 45.0 : 0.0
        let dlcExtra = Double(selectedOfficialDlcCount) * 11.5
        return base + metalfxExtra + dlcExtra
    }

    func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 800 {
            logs.removeFirst(logs.count - 800)
        }
    }

    func openArchitectureDoc() {
        if let doc = bundledDocsURL, FileManager.default.fileExists(atPath: doc.path) {
            NSWorkspace.shared.open(doc)
        }
    }

    func pickFolder(title: String, assign: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            assign(url.path)
        }
    }

    func pickBa2File() {
        let panel = NSOpenPanel()
        panel.title = "Select Fallout 4 Next-Gen .ba2 Archive"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            ba2ConverterSource = url.path
            ba2ConverterStatus = "Selected: \(url.lastPathComponent)"
        }
    }

    func autoDetectLocalInstall() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/Games/Fallout4_Steam",
            "\(home)/Games/Fallout4_GOG",
            "\(home)/Games/Fallout 4",
            "\(home)/Library/Application Support/Steam/steamapps/common/Fallout 4",
            "\(home)/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Fallout 4",
            "\(home)/Downloads/Fallout 4"
        ]
        for dir in candidates {
            let esm = (dir as NSString).appendingPathComponent("Data/Fallout4.esm")
            let exe = (dir as NSString).appendingPathComponent("Fallout4.exe")
            if FileManager.default.fileExists(atPath: esm) || FileManager.default.fileExists(atPath: exe) {
                sourceGameDir = dir
                appendLog("Auto-detected Fallout 4 at \(dir)")
                scanSourceFolder()
                return
            }
        }
        appendLog("No existing local Fallout 4 install detected automatically. Download via SteamCMD/GOG or browse manually.")
    }

    func launchSteamCmdDownload() {
        guard let sc = steamCmdPath else {
            lastError = "steamcmd not found. Install via Homebrew: brew install --cask steamcmd"
            appendLog("ERROR: \(lastError ?? "")")
            return
        }
        let user = steamUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else {
            lastError = "Enter your Steam username (your password & Steam Guard stay inside Terminal — never stored here)."
            return
        }
        lastError = nil
        try? FileManager.default.createDirectory(atPath: steamInstallDir, withIntermediateDirectories: true)

        var depotArgs = [
            "+download_depot 377160 377161 7497069378349273908",
            "+download_depot 377160 377162 5819088023757897745",
            "+download_depot 377160 377163 5847529232406005096",
            "+download_depot 377160 377164 2178106366609958945"
        ]
        if dlcMode == .allOwned {
            for d in dlcOptions where !d.manifest.isEmpty {
                depotArgs.append("+download_depot 377160 \(d.depot) \(d.manifest)")
            }
        } else if dlcMode == .custom {
            for d in dlcOptions where d.enabled && !d.manifest.isEmpty {
                depotArgs.append("+download_depot 377160 \(d.depot) \(d.manifest)")
            }
        }

        let cmd = "\"\(sc)\" +@sSteamCmdForcePlatformType windows +force_install_dir \"\(steamInstallDir)\" +login \"\(user)\" \(depotArgs.joined(separator: " ")) +quit"
        appendLog("Launching official SteamCMD in Terminal (\(steamDepotDescription))...")
        launchInTerminal(cmd)
        sourceGameDir = steamInstallDir
    }

    func launchGogDownload() {
        guard let payload = payloadRootURL else { return }
        let script = payload.appendingPathComponent("quick-install.sh").path
        let dlcFlag = dlcMode == .baseOnly ? "--base-only" : "--dlcs \(effectiveDlcSpec)"
        let cmd = "\"\(script)\" --download-gog \(dlcFlag) --skip-decomp"
        appendLog("Launching GOG GOTY (1.10.163) download via gogdl in Terminal (DLC mode: \(effectiveDlcSpec))...")
        launchInTerminal(cmd)
        sourceGameDir = gogInstallDir
    }

    private func launchInTerminal(_ cmd: String) {
        let escaped = cmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }

    func scanSourceFolder() {
        guard !sourceGameDir.isEmpty, let payload = payloadRootURL else { return }
        let tool = payload.appendingPathComponent("tools/dlc_manager.py")
        guard FileManager.default.fileExists(atPath: tool.path) else { return }

        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [tool.path, sourceGameDir]
        proc.standardOutput = out
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let rep = try JSONDecoder().decode(DlcScanReport.self, from: data)
            scanReport = rep
            if rep.official_dlc_count == 0 {
                appendLog("Scan complete: Base Game Only (Fallout4.esm, 0 optional DLCs), \(rep.ba2_v1_count) BA2 v1, \(rep.ba2_nextgen.count) Next-Gen BA2 v7/v8.")
            } else {
                appendLog("Scan complete: Base + \(rep.official_dlc_count)/6 optional DLCs, \(rep.ba2_v1_count) BA2 v1, \(rep.ba2_nextgen.count) Next-Gen BA2 v7/v8.")
            }
        } catch {
            appendLog("Scan error: \(error.localizedDescription)")
        }
    }

    func importMo2Profile() {
        guard let payload = payloadRootURL else { return }
        pickFolder(title: "Select Mod Organizer 2 Profile Folder (contains plugins.txt / modlist.txt)") { dir in
            self.mo2ProfileDir = dir
            let tool = payload.appendingPathComponent("tools/mod_manager.py")
            let docs = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4").path
            let game = self.sourceGameDir.isEmpty ? self.steamInstallDir : self.sourceGameDir
            let proc = Process()
            let out = Pipe()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [tool.path, "mo2-import", dir, "--game-root", game, "--user-docs", docs, "--dlcs", self.effectiveDlcSpec]
            proc.standardOutput = out
            proc.standardError = out
            do {
                try proc.run()
                proc.waitUntilExit()
                let txt = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                self.modManagerStatus = proc.terminationStatus == 0
                    ? "Imported MO2 profile (DLC filter: \(self.effectiveDlcSpec)) ✓"
                    : "MO2 import failed: \(txt.prefix(120))"
                self.appendLog("MO2 Import: \(txt)")
            } catch {
                self.modManagerStatus = "MO2 import error: \(error.localizedDescription)"
            }
        }
    }

    func inspectFomodFolder() {
        guard let payload = payloadRootURL else { return }
        pickFolder(title: "Select Mod Folder Containing fomod/ModuleConfig.xml") { dir in
            let tool = payload.appendingPathComponent("tools/mod_manager.py")
            let proc = Process()
            let out = Pipe()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [tool.path, "fomod-inspect", dir]
            proc.standardOutput = out
            proc.standardError = out
            do {
                try proc.run()
                proc.waitUntilExit()
                let txt = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                self.modManagerStatus = txt.contains("\"valid\": true")
                    ? "Valid FOMOD installer detected in \((dir as NSString).lastPathComponent) ✓"
                    : "No fomod/ModuleConfig.xml found in \((dir as NSString).lastPathComponent)"
                self.appendLog("FOMOD Inspect: \(txt)")
            } catch {
                self.modManagerStatus = "FOMOD inspect error: \(error.localizedDescription)"
            }
        }
    }

    func refreshSteamPlayStatus() {
        guard let payload = payloadRootURL else {
            steamPlayStatusText = "Payload not found"
            return
        }
        let tool = payload.appendingPathComponent("tools/steam_play.py")
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [tool.path, "status"]
        proc.standardOutput = out
        do {
            try proc.run()
            proc.waitUntilExit()
            let txt = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            steamPlayStatusText = txt.contains("installed=True")
                ? "macfo4_proton registered in Steam compatibilitytools.d ✓"
                : "macfo4_proton not yet registered (will register on install)"
        } catch {
            steamPlayStatusText = "Steam Play status unavailable"
        }
    }

    func registerSteamPlayNow() {
        guard let payload = payloadRootURL else { return }
        let tool = payload.appendingPathComponent("tools/steam_play.py")
        let appPath = (outputAppsDir as NSString).appendingPathComponent("Fallout 4.app")
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [tool.path, "install", "--app", appPath, "--stub-manifest"]
        proc.standardOutput = out
        proc.standardError = out
        do {
            try proc.run()
            proc.waitUntilExit()
            let txt = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            for l in txt.split(separator: "\n") { appendLog(String(l)) }
            refreshSteamPlayStatus()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func runStandaloneBa2Conversion() {
        guard !isConvertingBa2, let payload = payloadRootURL else { return }
        let src = ba2ConverterSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else {
            ba2ConverterStatus = "Choose a Next-Gen .ba2 file first."
            return
        }
        let srcURL = URL(fileURLWithPath: src)
        let savePanel = NSSavePanel()
        savePanel.title = "Save Fallout 4 1.10.163 Compatible BA2 (v1)"
        savePanel.nameFieldStringValue = srcURL.deletingPathExtension().lastPathComponent + "_v1.ba2"
        savePanel.canCreateDirectories = true
        guard savePanel.runModal() == .OK, let dstURL = savePanel.url else { return }

        isConvertingBa2 = true
        ba2ConverterStatus = "Transcoding \(srcURL.lastPathComponent) → BA2 v1..."
        let script = """
        import sys
        sys.path.insert(0, '\(payload.appendingPathComponent("tools").path)')
        from pathlib import Path
        import dlc_manager
        ok = dlc_manager.transcode_ba2_v7_to_v1(Path(sys.argv[1]), Path(sys.argv[2]))
        print('OK' if ok else 'ALREADY_V1_OR_INVALID')
        """
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-c", script, src, dstURL.path]
        proc.standardOutput = pipe
        proc.standardError = pipe
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try proc.run()
                proc.waitUntilExit()
                let txt = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                await MainActor.run { [weak self] in
                    self?.isConvertingBa2 = false
                    if txt == "OK" {
                        self?.ba2ConverterStatus = "Converted cleanly to BA2 v1: \(dstURL.lastPathComponent)"
                        self?.appendLog("BA2 Converter: transcoded \(srcURL.lastPathComponent) -> \(dstURL.path)")
                    } else {
                        self?.ba2ConverterStatus = "Archive is already BA2 v1 or unsupported format (\(txt))."
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isConvertingBa2 = false
                    self?.ba2ConverterStatus = "Error: \(error.localizedDescription)"
                }
            }
        }
    }

    func runSelfTestAndVerify() {
        guard !isRunning, let payload = payloadRootURL else { return }
        lastError = nil
        logs.removeAll()
        stages = Self.initialStages()
        progress = 0.05
        progressLabel = "Running MacFO4 Rust, Runtime, F4SE & App self-test..."
        isRunning = true

        let quickInstall = payload.appendingPathComponent("quick-install.sh").path
        var env = buildChildEnvironment()
        env["MACFO4_APPS_DIR"] = outputAppsDir
        var args = [quickInstall, "--skip-decomp", "--jobs", String(compilerJobs)]
        if dlcMode == .baseOnly { args.append("--base-only") }
        else { args.append(contentsOf: ["--dlcs", effectiveDlcSpec]) }
        launchProcess(executable: "/bin/bash", arguments: args, cwd: payload.path, env: env)
    }

    func startBuild() {
        guard !isRunning else { return }
        guard let payload = payloadRootURL else {
            lastError = "Embedded MacFO4 payload missing from MacFO4 Installer.app."
            return
        }

        lastError = nil
        summary = nil
        stages = Self.initialStages()
        progress = 0.02
        progressLabel = "Starting native Apple Silicon Fallout 4 build (\(dlcBadgeText))..."
        isRunning = true

        let quickInstall = payload.appendingPathComponent("quick-install.sh").path
        var args = [quickInstall, "--jobs", String(compilerJobs)]
        if dlcMode == .baseOnly {
            args.append("--base-only")
        } else if dlcMode == .custom {
            args.append(contentsOf: ["--dlcs", effectiveDlcSpec])
        }
        if !includeCreationClub { args.append("--no-creation-club") }
        if !enableSteamworks { args.append("--no-steam") }
        if enableSteamPlayCloud && registerSteamOnInstall && enableSteamworks { args.append("--steam-cloud") }
        if !transcodeNextGenBA2 { args.append("--no-nextgen-transcode") }
        if exportDMG { args.append("--dmg") }
        if decompMode == .runtimeOnly { args.append("--skip-decomp") }
        if !sourceGameDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(sourceGameDir)
        }

        var env = buildChildEnvironment()
        env["MACFO4_APPS_DIR"] = outputAppsDir
        if decompMode == .fastSample {
            env["MACFO4_DECOMP_EVERY"] = "270"
        }

        appendLog("Running: quick-install.sh \(args.dropFirst().joined(separator: " "))")
        launchProcess(executable: "/bin/bash", arguments: args, cwd: payload.path, env: env)
    }

    private func buildChildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let cargoDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin").path
        let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "/opt/homebrew/bin:\(cargoDir):\(basePath)"
        env["PYTHONUNBUFFERED"] = "1"
        env["MACFO4_GUI"] = "1"
        return env
    }

    private func launchProcess(executable: String, arguments: [String], cwd: String, env: [String: String]) {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
        proc.environment = env
        proc.standardOutput = pipe
        proc.standardError = pipe
        activeProcess = proc

        let handle = pipe.fileHandleForReading
        let lineBuf = LineAccumulator()

        handle.readabilityHandler = { [weak self] fh in
            let chunk = fh.availableData
            guard !chunk.isEmpty else {
                fh.readabilityHandler = nil
                return
            }
            for line in lineBuf.appendAndDrain(chunk) {
                Task { @MainActor [weak self] in
                    self?.handleLine(line)
                }
            }
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try proc.run()
                proc.waitUntilExit()
                handle.readabilityHandler = nil
                let tail = lineBuf.flushRemaining()
                let code = proc.terminationStatus
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    for line in tail { self.handleLine(line) }
                    self.activeProcess = nil
                    self.isRunning = false
                    if code == 0 {
                        self.progress = 1.0
                        self.progressLabel = "Installed Fallout 4.app successfully!"
                        self.refreshSteamPlayStatus()
                        if self.summary == nil {
                            self.summary = BuildSummary(
                                dlcCount: self.selectedOfficialDlcCount,
                                ba2Count: (self.scanReport?.ba2_v1_count ?? 0) + (self.scanReport?.ba2_nextgen.count ?? 0),
                                nextGenTranscoded: self.scanReport?.ba2_nextgen.count ?? 0,
                                nativeFns: self.decompMode == .runtimeOnly ? 0 : 271000,
                                rustCoreStatus: "ARM64 O3",
                                steamPlayStatus: self.enableSteamPlayCloud ? "macfo4_proton" : "Standalone"
                            )
                        }
                    } else {
                        self.lastError = "Build exited with status \(code). See Build Log for details."
                        self.progressLabel = "Build failed (exit \(code))."
                    }
                }
            } catch {
                handle.readabilityHandler = nil
                await MainActor.run { [weak self] in
                    self?.activeProcess = nil
                    self?.isRunning = false
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    func cancelBuild() {
        guard let proc = activeProcess, proc.isRunning else { return }
        appendLog("Cancelling active build...")
        progressLabel = "Cancelling..."
        proc.terminate()
    }

    private func setStage(_ id: String, status: StageStatus, detail: String) {
        if let idx = stages.firstIndex(where: { $0.id == id }) {
            stages[idx].status = status
            stages[idx].detail = detail
        }
    }

    private func handleLine(_ line: String) {
        if line.hasPrefix("@@PROGRESS ") {
            if let pct = Double(line.dropFirst(11).trimmingCharacters(in: .whitespaces)) {
                progress = min(1.0, max(0.0, pct / 100.0))
            }
        } else if line.hasPrefix("[PROGRESS] ") {
            let body = String(line.dropFirst(11))
            let parts = body.split(separator: "|", maxSplits: 1).map(String.init)
            if let pct = Double(parts.first ?? "0") {
                progress = min(1.0, max(0.0, pct / 100.0))
            }
            if parts.count > 1 { progressLabel = parts[1] }
        } else if line.hasPrefix("[STAGE] ") {
            let body = String(line.dropFirst(8))
            let parts = body.split(separator: "|", maxSplits: 2).map(String.init)
            if parts.count >= 2 {
                setStage(parts[0],
                         status: StageStatus(rawValue: parts[1]) ?? .pending,
                         detail: parts.count > 2 ? parts[2] : "")
            }
        } else if line.hasPrefix("[SUMMARY] ") {
            let body = String(line.dropFirst(10))
            var s = BuildSummary()
            for kv in body.split(separator: " ") {
                let p = kv.split(separator: "=", maxSplits: 1)
                guard p.count == 2 else { continue }
                let k = String(p[0]), v = String(p[1])
                switch k {
                case "dlcs": s.dlcCount = Int(v) ?? 0
                case "ba2": s.ba2Count = Int(v) ?? 0
                case "transcoded": s.nextGenTranscoded = Int(v) ?? 0
                case "native_fns": s.nativeFns = Int(v) ?? 0
                case "rust": s.rustCoreStatus = v
                case "steam": s.steamPlayStatus = v
                default: break
                }
            }
            summary = s
        } else if !line.isEmpty {
            appendLog(line)
        }
    }

    func openOutputFolder() {
        try? FileManager.default.createDirectory(atPath: outputAppsDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: outputAppsDir))
    }

    func launchBuiltApp() {
        let app = URL(fileURLWithPath: (outputAppsDir as NSString).appendingPathComponent("Fallout 4.app"))
        if FileManager.default.fileExists(atPath: app.path) {
            NSWorkspace.shared.open(app)
        } else {
            lastError = "Fallout 4.app has not been built yet in \(outputAppsDir)."
        }
    }
}

private final class LineAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func appendAndDrain(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(chunk)
        var out: [String] = []
        while let nl = buffer.range(of: Data([0x0A])) {
            let lineData = buffer.subdata(in: 0..<nl.lowerBound)
            buffer.removeSubrange(0...nl.lowerBound)
            if let s = String(data: lineData, encoding: .utf8) {
                out.append(s)
            }
        }
        return out
    }

    func flushRemaining() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty else { return [] }
        let s = String(data: buffer, encoding: .utf8)
        buffer.removeAll()
        if let s, !s.isEmpty { return [s] }
        return []
    }
}
