import SwiftUI

struct BudgetGauge: View {
    let title: String
    let used: Double
    let limit: Double
    let unit: String
    let accent: Color

    private var ratio: Double {
        guard limit > 0 else { return 0 }
        return min(1.0, max(0.0, used / limit))
    }

    private var isOver: Bool { used > limit }
    private var barColor: Color {
        if isOver { return .red }
        if ratio > 0.85 { return .orange }
        return accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%.1f / %.1f %@", used, limit, unit))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(isOver ? .red : .secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.08))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(barColor)
                        .frame(width: geo.size.width * ratio)
                }
            }
            .frame(height: 10)
        }
    }
}

struct MacDisplayPreview: View {
    let theme: HudThemeOption
    let controlScheme: ControlSchemeOption
    let resolution: ResolutionPreset
    let fpsCap: Int
    let metalfx: Bool
    let steamOverlay: Bool
    let dlcBadge: String

    var body: some View {
        let acc = theme.color
        VStack(spacing: 12) {
            HStack {
                badgePill(side: "METAL 3", action: metalfx ? "METALFX ON" : "NATIVE", color: acc)
                Spacer()
                Text("APPLE SILICON ARM64 • \(dlcBadge)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                badgePill(side: "STEAM", action: steamOverlay ? "OVERLAY + CLOUD" : "OFFLINE",
                          color: steamOverlay ? Color(red: 0.34, green: 0.85, blue: 1.0) : Color.gray)
            }

            // Sleek MacBook Pro / Apple Studio Display bezel frame
            VStack(spacing: 0) {
                ZStack {
                    // Commonwealth dusk sky & skyline
                    LinearGradient(
                        colors: [
                            Color(red: 0.14, green: 0.22, blue: 0.26),
                            Color(red: 0.24, green: 0.22, blue: 0.18),
                            Color(red: 0.11, green: 0.12, blue: 0.11)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )

                    // Stylized Boston skyline & Vault 111 ridge
                    VStack(spacing: 0) {
                        Spacer()
                        HStack(alignment: .bottom, spacing: 6) {
                            Rectangle().fill(Color.black.opacity(0.45)).frame(width: 24, height: 52)
                            Rectangle().fill(Color.black.opacity(0.55)).frame(width: 34, height: 82)
                            Rectangle().fill(Color.black.opacity(0.40)).frame(width: 18, height: 44)
                            Rectangle().fill(Color.black.opacity(0.60)).frame(width: 44, height: 96)
                            Rectangle().fill(Color.black.opacity(0.50)).frame(width: 28, height: 64)
                            Spacer()
                            // Stylized Power Armor silhouette on right foreground
                            VStack(spacing: 2) {
                                Circle().fill(Color.black.opacity(0.70)).frame(width: 22, height: 22)
                                RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.68)).frame(width: 44, height: 68)
                            }
                            .padding(.trailing, 34)
                        }
                        .padding(.horizontal, 18)
                        Rectangle()
                            .fill(Color(red: 0.16, green: 0.15, blue: 0.13))
                            .frame(height: 28)
                    }

                    // Center crosshair
                    ZStack {
                        Rectangle().fill(acc.opacity(0.9)).frame(width: 18, height: 1.5)
                        Rectangle().fill(acc.opacity(0.9)).frame(width: 1.5, height: 18)
                        Circle().stroke(acc, lineWidth: 1).frame(width: 9, height: 9)
                    }

                    // Fallout 4 HUD overlay
                    VStack {
                        HStack(alignment: .top) {
                            hudChip(top: "SANCTUARY HILLS", bottom: "COMMONWEALTH • \(dlcBadge)", acc: acc)
                            Spacer()
                            if steamOverlay {
                                hudChip(top: "STEAM OVERLAY", bottom: "SHIFT+TAB • APP 377160", acc: Color(red: 0.34, green: 0.85, blue: 1.0))
                            }
                            Spacer()
                            hudChip(
                                top: fpsCap == 0 ? "UNLOCKED FPS" : "\(fpsCap) FPS • METAL",
                                bottom: "\(resolution.rawValue) • RUST CORE",
                                acc: acc
                            )
                        }
                        Spacer()
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("HP  [STIMPAK]")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(acc)
                                RoundedRectangle(cornerRadius: 2).fill(acc).frame(width: 96, height: 6)
                            }
                            .padding(6)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(acc.opacity(0.45), lineWidth: 1))

                            Spacer()

                            // Compass bar
                            VStack(spacing: 2) {
                                Text("W   •   NW   •   [N]   •   NE   •   E")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(acc)
                                Rectangle().fill(acc.opacity(0.6)).frame(width: 170, height: 1.5)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))

                            Spacer()

                            VStack(alignment: .trailing, spacing: 3) {
                                Text("AP  •  LASER RIFLE 24/180")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(acc)
                                RoundedRectangle(cornerRadius: 2).fill(acc).frame(width: 96, height: 6)
                            }
                            .padding(6)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(acc.opacity(0.45), lineWidth: 1))
                        }
                    }
                    .padding(10)
                }
                .frame(width: 520, height: 248)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(acc.opacity(0.65), lineWidth: 1.5))
                .padding(10)
                .background(Color(red: 0.09, green: 0.095, blue: 0.105), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1.2))

                // Subtle aluminum stand chin
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 140, height: 8)
            }

            Text(controlScheme.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func badgePill(side: String, action: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(side)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(action)
                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                .foregroundStyle(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color, in: RoundedRectangle(cornerRadius: 4))
        }
    }

    private func hudChip(top: String, bottom: String, acc: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(top).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(acc)
            Text(bottom).font(.system(size: 7, design: .monospaced)).foregroundStyle(Color.white.opacity(0.85))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(acc.opacity(0.4), lineWidth: 1))
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}
