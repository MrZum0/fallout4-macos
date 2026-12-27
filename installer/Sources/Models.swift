import Foundation
import SwiftUI

enum NavTab: String, CaseIterable, Identifiable {
    case steam = "Steam & Sources"
    case optimize = "Graphics & Rust Core"
    case controls = "Steam, F4SE & Controls"
    case build = "Build & Install"
    case roadmap = "Roadmap"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .steam: return "externaldrive.badge.plus"
        case .optimize: return "slider.horizontal.3"
        case .controls: return "gamecontroller"
        case .build: return "shippingbox.fill"
        case .roadmap: return "list.bullet.clipboard"
        }
    }
}

enum DlcInstallMode: String, CaseIterable, Identifiable {
    case baseOnly = "base"
    case allOwned = "all"
    case custom = "custom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .baseOnly: return "Base Game Only (No DLCs)"
        case .allOwned: return "All Owned / Detected DLCs"
        case .custom: return "Custom DLC Selection"
        }
    }
}

struct OptionalDlcOption: Identifiable {
    let id: String
    let slug: String
    let filename: String
    let name: String
    let appid: UInt32
    let depot: UInt32
    let manifest: String
    let isOfficialStoryOrWorkshop: Bool
    var enabled: Bool

    static func defaults() -> [OptionalDlcOption] {
        [
            OptionalDlcOption(id: "DLCRobot.esm", slug: "automatron", filename: "DLCRobot.esm", name: "Automatron", appid: 435870, depot: 435870, manifest: "1691678129192680960", isOfficialStoryOrWorkshop: true, enabled: true),
            OptionalDlcOption(id: "DLCworkshop01.esm", slug: "wasteland_workshop", filename: "DLCworkshop01.esm", name: "Wasteland Workshop", appid: 435880, depot: 435880, manifest: "1255562923187931216", isOfficialStoryOrWorkshop: true, enabled: true),
            OptionalDlcOption(id: "DLCCoast.esm", slug: "far_harbor", filename: "DLCCoast.esm", name: "Far Harbor", appid: 435881, depot: 435881, manifest: "1207717296920736193", isOfficialStoryOrWorkshop: true, enabled: true),
            OptionalDlcOption(id: "DLCworkshop02.esm", slug: "contraptions", filename: "DLCworkshop02.esm", name: "Contraptions Workshop", appid: 480630, depot: 480630, manifest: "5527412439359349504", isOfficialStoryOrWorkshop: true, enabled: true),
            OptionalDlcOption(id: "DLCworkshop03.esm", slug: "vault_tec", filename: "DLCworkshop03.esm", name: "Vault-Tec Workshop", appid: 480631, depot: 480631, manifest: "6599384245424196557", isOfficialStoryOrWorkshop: true, enabled: true),
            OptionalDlcOption(id: "DLCNukaWorld.esm", slug: "nuka_world", filename: "DLCNukaWorld.esm", name: "Nuka-World", appid: 490650, depot: 490650, manifest: "4873048792354485093", isOfficialStoryOrWorkshop: true, enabled: true),
            OptionalDlcOption(id: "DLCUltraHighResolution.esm", slug: "high_res", filename: "DLCUltraHighResolution.esm", name: "High Resolution Texture Pack", appid: 540810, depot: 540810, manifest: "", isOfficialStoryOrWorkshop: false, enabled: false)
        ]
    }
}

enum AppleSiliconTier: Int, CaseIterable, Identifiable {
    case m1Base = 8
    case m2Pro = 16
    case m3Max = 36
    case m4Ultra = 64

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .m1Base: return "M1 / M2 (8–16 GB)"
        case .m2Pro: return "M1–M4 Pro (16–24 GB)"
        case .m3Max: return "M2–M4 Max (36–48 GB)"
        case .m4Ultra: return "M4–M6 Max/Ultra (64+ GB)"
        }
    }

    var recommendedRamGB: Double {
        switch self {
        case .m1Base: return 8.0
        case .m2Pro: return 16.0
        case .m3Max: return 36.0
        case .m4Ultra: return 64.0
        }
    }
}

enum RenderBackendOption: Int, CaseIterable, Identifiable {
    case auto = 0
    case nativeMetal = 1
    case dxmt = 2

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .auto: return "Auto (Native Metal 3 + Rust f4-dxbc / DXMT — Recommended)"
        case .nativeMetal: return "Native Metal 3 Deferred PBR + Rust f4-dxbc SM5→MSL"
        case .dxmt: return "DXMT (D3D11 on Metal 3, if libdxmt.dylib installed)"
        }
    }
}

enum ResolutionPreset: String, CaseIterable, Identifiable {
    case hd720 = "1280×720"
    case fhd1080 = "1920×1080"
    case qhd1440 = "2560×1440"
    case uhd4k = "3840×2160"

    var id: String { rawValue }

    var vramEstimateMB: Double {
        switch self {
        case .hd720: return 1450.0
        case .fhd1080: return 2250.0
        case .qhd1440: return 3200.0
        case .uhd4k: return 4600.0
        }
    }
}

enum DecompBuildMode: String, CaseIterable, Identifiable {
    case full = "full"
    case fastSample = "sample"
    case runtimeOnly = "runtime"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "Full f4_decomp Native ARM64 (99.3% Closure — Cached)"
        case .fastSample: return "Fast Incremental Build (Changed / Flagship Units)"
        case .runtimeOnly: return "Runtime Shell + Rust Core Only (Fastest Dev Build)"
        }
    }
}

enum ControlSchemeOption: Int, CaseIterable, Identifiable {
    case autoGamepad = 0
    case keyboardMouse = 1
    case dualSense = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .autoGamepad: return "Auto (DualSense / Xbox / MFi + Keyboard/Mouse)"
        case .keyboardMouse: return "Raw Keyboard & Mouse (macOS Native)"
        case .dualSense: return "PlayStation DualSense / Xbox XInput Bridge"
        }
    }

    var summary: String {
        switch self {
        case .autoGamepad:
            return "GameController.framework auto-maps DualSense, Xbox & MFi controllers alongside raw mouse & keyboard."
        case .keyboardMouse:
            return "Direct macOS NSEvent keyboard & raw mouse delta input with borderless cursor capture."
        case .dualSense:
            return "Full XInputGetState bridge • L2/R2 Aim/Fire • L1 V.A.T.S. • Touchpad/View Camera • Pip-Boy & Workshop controls."
        }
    }
}

enum HudThemeOption: Int, CaseIterable, Identifiable {
    case vaultGreen = 0
    case mojaveAmber = 1
    case cryoCyan = 2
    case crispWhite = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .vaultGreen: return "Pip-Boy Green"
        case .mojaveAmber: return "Mojave Amber"
        case .cryoCyan: return "Vault 111 Cyan"
        case .crispWhite: return "High-Contrast White"
        }
    }

    var color: Color {
        switch self {
        case .vaultGreen: return Color(red: 0.29, green: 1.0, blue: 0.47)
        case .mojaveAmber: return Color(red: 1.0, green: 0.71, blue: 0.26)
        case .cryoCyan: return Color(red: 0.34, green: 0.85, blue: 1.0)
        case .crispWhite: return Color(red: 0.96, green: 0.97, blue: 0.98)
        }
    }
}

struct ScannedDlc: Codable, Identifiable {
    var id: String { filename }
    let filename: String
    let name: String
    let appid: UInt32
    let depot: UInt32
    let present: Bool
    let path: String?
}

struct NextGenBa2Item: Codable, Identifiable {
    var id: String { file }
    let file: String
    let version: Int
    let kind: String
}

struct DlcScanReport: Codable {
    let game_root: String
    let data_dir: String
    let base_present: Bool?
    let dlcs: [ScannedDlc]
    let official_dlc_count: Int
    let mode_summary: String?
    let ba2_v1_count: Int
    let ba2_nextgen: [NextGenBa2Item]
}

enum StageStatus: String {
    case pending
    case active
    case done
    case error
}

struct PipelineStage: Identifiable {
    let id: String
    let title: String
    var status: StageStatus = .pending
    var detail: String = "Waiting"
}

struct BuildSummary {
    var dlcCount: Int = 0
    var ba2Count: Int = 0
    var nextGenTranscoded: Int = 0
    var nativeFns: Int = 0
    var rustCoreStatus: String = "Ready"
    var steamPlayStatus: String = "Configured"
}
