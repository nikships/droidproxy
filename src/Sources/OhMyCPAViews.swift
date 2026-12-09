import AppKit
import SwiftUI

/// Factory's product palette (factory-design tokens.json, dark set). Used only
/// by the Oh My CPA surfaces.
enum FactoryTheme {
    static let base = Color(red: 0x02 / 255, green: 0x02 / 255, blue: 0x02 / 255)
    static let surface = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255)
    static let raised = Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x10 / 255)
    static let border = Color.white.opacity(0.09)
    static let borderStrong = Color.white.opacity(0.18)
    static let text = Color(red: 0xEE / 255, green: 0xEE / 255, blue: 0xEE / 255)
    static let textSecondary = Color(red: 0x8C / 255, green: 0x8C / 255, blue: 0x8C / 255)
    static let textTertiary = Color.white.opacity(0.32)
    static let accent = Color(red: 0xEE / 255, green: 0x60 / 255, blue: 0x18 / 255)
    static let accentBright = Color(red: 0xEF / 255, green: 0x6F / 255, blue: 0x2E / 255)
    static let danger = Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)
    static let radius: CGFloat = 3
    static let motion = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.15)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// The Oh My CPA mark (apps/web/public/favicon.svg, viewBox 2 2 60 60): a
/// squared ring and the "reading" block in its lower-right corner.
struct OhMyCPAMark: View {
    var ink: Color
    var reading: Color

    var body: some View {
        ZStack {
            OhMyCPAMarkShape(part: .ring).fill(ink)
            OhMyCPAMarkShape(part: .reading).fill(reading)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct OhMyCPAMarkShape: Shape {
    enum Part { case ring, reading }
    let part: Part

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 60
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 2) * scale, y: rect.minY + (y - 2) * scale)
        }
        var path = Path()
        switch part {
        case .ring:
            path.move(to: p(13, 2))
            path.addLine(to: p(51, 2))
            path.addArc(tangent1End: p(62, 2), tangent2End: p(62, 13), radius: 11 * scale)
            path.addLine(to: p(62, 30))
            path.addLine(to: p(47, 30))
            path.addLine(to: p(47, 19))
            path.addArc(tangent1End: p(47, 17), tangent2End: p(45, 17), radius: 2 * scale)
            path.addLine(to: p(19, 17))
            path.addArc(tangent1End: p(17, 17), tangent2End: p(17, 19), radius: 2 * scale)
            path.addLine(to: p(17, 45))
            path.addArc(tangent1End: p(17, 47), tangent2End: p(19, 47), radius: 2 * scale)
            path.addLine(to: p(26, 47))
            path.addLine(to: p(26, 62))
            path.addLine(to: p(13, 62))
            path.addArc(tangent1End: p(2, 62), tangent2End: p(2, 51), radius: 11 * scale)
            path.addLine(to: p(2, 13))
            path.addArc(tangent1End: p(2, 2), tangent2End: p(13, 2), radius: 11 * scale)
        case .reading:
            path.move(to: p(47, 36))
            path.addLine(to: p(62, 36))
            path.addLine(to: p(62, 51))
            path.addArc(tangent1End: p(62, 62), tangent2End: p(51, 62), radius: 11 * scale)
            path.addLine(to: p(32, 62))
            path.addLine(to: p(32, 47))
            path.addLine(to: p(45, 47))
            path.addArc(tangent1End: p(47, 47), tangent2End: p(47, 45), radius: 2 * scale)
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Header button

/// The title-bar button: installs Oh My CPA on first use, opens the signed-in
/// dashboard after that. The mark's corner turns orange while it runs.
struct OhMyCPAHeaderButton: View {
    @ObservedObject var manager: OhMyCPAManager
    let onOpen: () -> Void
    let onShowDetails: () -> Void
    let onUninstall: () -> Void
    @State private var hovering = false

    private var running: Bool { manager.phase == .running }
    private var failed: Bool {
        if case .failed = manager.phase { return true }
        return false
    }

    var body: some View {
        Button(action: onOpen) {
            ZStack {
                if manager.isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.8)
                } else {
                    OhMyCPAMark(
                        ink: hovering ? FactoryTheme.text : Color.white.opacity(0.75),
                        reading: failed ? FactoryTheme.danger : (running ? FactoryTheme.accent : Color.white.opacity(0.35))
                    )
                    .frame(width: 13, height: 13)
                }
            }
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: FactoryTheme.radius, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.10 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: FactoryTheme.radius, style: .continuous)
                    .strokeBorder(hovering ? FactoryTheme.accent.opacity(0.8) : FactoryTheme.borderStrong, lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                if manager.updateAvailable {
                    Circle()
                        .fill(FactoryTheme.accent)
                        .frame(width: 5, height: 5)
                        .offset(x: -3, y: 3)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(FactoryTheme.motion) { hovering = inside }
        }
        .pointingHandCursor()
        .help(helpText)
        .accessibilityLabel("Oh My CPA")
        .accessibilityHint(manager.isInstalled ? "Opens the request analytics dashboard" : "Offers to install the request analytics dashboard")
        .contextMenu {
            if manager.isInstalled {
                Button("Open Dashboard", action: onOpen)
                Button("Copy Sign-in Key") { _ = manager.copySignInKey() }
                if manager.droidAvailable {
                    if manager.droidConnected {
                        Button("Disconnect from Droid") { Task { _ = await manager.disconnectDroid() } }
                    } else {
                        Button("Connect to Droid (MCP)") { Task { _ = await manager.connectDroid() } }
                    }
                }
                if manager.updateAvailable, let latest = manager.latestVersion {
                    Button("Update to v\(latest)") { onShowDetails(); Task { _ = await manager.install(connectDroid: false) } }
                }
                Divider()
                Button("Restart") { Task { await manager.restart() } }
                Button("Show Log") { NSWorkspace.shared.open(manager.paths.log) }
                Button("Uninstall…", action: onUninstall)
            } else {
                Button("Install Oh My CPA…", action: onShowDetails)
            }
        }
    }

    private var helpText: String {
        guard manager.isInstalled else { return "Oh My CPA: request analytics for DroidProxy (not installed)" }
        if manager.updateAvailable, let latest = manager.latestVersion {
            return "Open Oh My CPA. Update to v\(latest) available (right-click)."
        }
        switch manager.phase {
        case .failed(let reason): return reason
        default: return "Open Oh My CPA (right-click for more)"
        }
    }
}

// MARK: - Sheet

/// Install prompt, install progress, and the failure view, in Factory's
/// product style: flat surfaces, hairlines, uppercase mono chrome.
struct OhMyCPASheet: View {
    @ObservedObject var manager: OhMyCPAManager
    let onClose: () -> Void
    let onInstalled: () -> Void
    @State private var connectDroid = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(FactoryTheme.border).frame(height: 1)
            VStack(alignment: .leading, spacing: 18) {
                content
            }
            .padding(20)
            Rectangle().fill(FactoryTheme.border).frame(height: 1)
            footer
        }
        .frame(width: 460)
        .background(FactoryTheme.surface)
        .preferredColorScheme(.dark)
        .onAppear { manager.refreshDroidState() }
    }

    private var installed: Bool { manager.isInstalled }

    private var header: some View {
        HStack(spacing: 10) {
            OhMyCPAMark(ink: FactoryTheme.text, reading: FactoryTheme.accent)
                .frame(width: 14, height: 14)
            Text("OH MY CPA")
                .font(FactoryTheme.mono(11, .semibold))
                .tracking(1.4)
                .foregroundColor(FactoryTheme.text)
            if let version = manager.installedVersion {
                Text("V\(version)")
                    .font(FactoryTheme.mono(10))
                    .tracking(0.8)
                    .foregroundColor(FactoryTheme.textTertiary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(FactoryTheme.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .disabled(manager.isBusy)
            .help("Close")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var content: some View {
        switch manager.phase {
        case .installing(let step):
            progress(step)
        case .starting:
            progress(.starting)
        case .failed(let reason):
            failure(reason)
        default:
            if installed { installedSummary } else { intro }
        }
    }

    // MARK: Intro

    private var intro: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("See every request DroidProxy serves")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(FactoryTheme.text)
                Text("Oh My CPA is a free, open-source dashboard for the CLIProxyAPI backend inside DroidProxy: each request with its model, account, tokens, latency and cost, plus spend over time and quota per account.")
                    .font(.system(size: 12))
                    .foregroundColor(FactoryTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            section("01", "WHAT INSTALL DOES") {
                bullet("Downloads Oh My CPA (about 23 MB) from its GitHub release and checks the SHA-256.")
                bullet("Runs it on this Mac only, while DroidProxy runs.")
                bullet("Restarts DroidProxy's backend once, for about two seconds, so the dashboard can read it.")
            }

            section("02", "GOOD TO KNOW") {
                bullet("DroidProxy signs you in whenever it opens the dashboard.")
                bullet("History starts now. Requests made before install aren't recorded.")
                bullet("Config edits made in Oh My CPA last until DroidProxy next rewrites its config. Use DroidProxy's own switches for anything you want to keep.")
            }

            if manager.droidAvailable {
                droidToggle
            }
        }
    }

    private var droidToggle: some View {
        Button {
            withAnimation(FactoryTheme.motion) { connectDroid.toggle() }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(connectDroid ? FactoryTheme.accent : Color.clear)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(connectDroid ? FactoryTheme.accent : FactoryTheme.borderStrong, lineWidth: 1)
                    if connectDroid {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(FactoryTheme.base)
                    }
                }
                .frame(width: 14, height: 14)
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CONNECT TO DROID")
                        .font(FactoryTheme.mono(10, .semibold))
                        .tracking(1.2)
                        .foregroundColor(FactoryTheme.text)
                    Text("Adds Oh My CPA as an MCP server in ~/.factory/mcp.json, so you can ask Droid what you spent today or which account is near its limit.")
                        .font(.system(size: 11))
                        .foregroundColor(FactoryTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: FactoryTheme.radius).fill(FactoryTheme.raised))
            .overlay(RoundedRectangle(cornerRadius: FactoryTheme.radius).strokeBorder(FactoryTheme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(connectDroid ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Installed

    private var installedSummary: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(manager.phase == .running ? "Oh My CPA is running" : "Oh My CPA is installed")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(FactoryTheme.text)
                if let url = manager.settings?.dashboardURL {
                    Text(url.absoluteString)
                        .font(FactoryTheme.mono(11))
                        .foregroundColor(FactoryTheme.textSecondary)
                        .textSelection(.enabled)
                }
            }
            if manager.updateAvailable, let latest = manager.latestVersion {
                Text("Version \(latest) is available. Updating keeps your history and settings.")
                    .font(.system(size: 12))
                    .foregroundColor(FactoryTheme.textSecondary)
            }
        }
    }

    // MARK: Progress

    private func progress(_ step: OhMyCPAManager.InstallStep) -> some View {
        let steps: [(OhMyCPAManager.InstallStep, String)] = [
            (.checking, "FIND LATEST RELEASE"),
            (.downloading(fraction: 0), "DOWNLOAD"),
            (.verifying, "VERIFY SHA-256"),
            (.restartingBackend, "RESTART BACKEND"),
            (.starting, "START DASHBOARD"),
        ]
        let current = steps.firstIndex { Self.sameStep($0.0, step) } ?? 0
        return VStack(alignment: .leading, spacing: 16) {
            Text(installed && manager.phase == .starting ? "Starting Oh My CPA" : "Installing Oh My CPA")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(FactoryTheme.text)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 10) {
                        Text(String(format: "%02d", index + 1))
                            .font(FactoryTheme.mono(10, .semibold))
                            .foregroundColor(index <= current ? FactoryTheme.accent : FactoryTheme.textTertiary)
                        Text(item.1)
                            .font(FactoryTheme.mono(10, .semibold))
                            .tracking(1.2)
                            .foregroundColor(index < current ? FactoryTheme.textSecondary : (index == current ? FactoryTheme.text : FactoryTheme.textTertiary))
                        Spacer()
                        if index < current {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(FactoryTheme.textSecondary)
                        } else if index == current {
                            if case .downloading(let fraction) = step {
                                Text("\(Int(fraction * 100))%")
                                    .font(FactoryTheme.mono(10))
                                    .foregroundColor(FactoryTheme.text)
                                    .monospacedDigit()
                            } else {
                                ProgressView().controlSize(.mini).scaleEffect(0.7)
                            }
                        }
                    }
                }
            }
            if case .downloading(let fraction) = step {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(FactoryTheme.border)
                        Rectangle().fill(FactoryTheme.accent)
                            .frame(width: geometry.size.width * CGFloat(min(max(fraction, 0), 1)))
                    }
                }
                .frame(height: 2)
                .animation(.linear(duration: 0.12), value: fraction)
            }
        }
    }

    private static func sameStep(_ a: OhMyCPAManager.InstallStep, _ b: OhMyCPAManager.InstallStep) -> Bool {
        switch (a, b) {
        case (.downloading, .downloading): return true
        default: return a == b
        }
    }

    // MARK: Failure

    private func failure(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(installed ? "Oh My CPA isn't running" : "Install didn't finish")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(FactoryTheme.text)
            Text(reason)
                .font(FactoryTheme.mono(11))
                .foregroundColor(FactoryTheme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: FactoryTheme.radius).fill(FactoryTheme.danger.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: FactoryTheme.radius).strokeBorder(FactoryTheme.danger.opacity(0.45), lineWidth: 1))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Link(destination: URL(string: "https://github.com/\(OhMyCPA.repository)")!) {
                HStack(spacing: 4) {
                    Text("GITHUB")
                    Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .semibold))
                }
                .font(FactoryTheme.mono(10, .medium))
                .tracking(1)
                .foregroundColor(FactoryTheme.textTertiary)
            }
            .pointingHandCursor()
            .help("github.com/\(OhMyCPA.repository) (MIT). Made by WizisCool, not by DroidProxy.")
            if installed, !manager.isBusy {
                FactoryButton("LOG", style: .quiet) { NSWorkspace.shared.open(manager.paths.log) }
                    .help("Open ~/.droidproxy/oh-my-cpa/oh-my-cpa.log")
            }
            Spacer()
            actions
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var actions: some View {
        switch manager.phase {
        case .installing, .starting:
            EmptyView()
        case .failed:
            FactoryButton("CLOSE", style: .secondary, action: onClose)
            FactoryButton("TRY AGAIN", style: .primary, action: installed ? openAgain : install)
        default:
            if installed {
                FactoryButton("CLOSE", style: .secondary, action: onClose)
                if manager.updateAvailable, let latest = manager.latestVersion {
                    FactoryButton("UPDATE TO V\(latest)", style: .secondary, action: install)
                }
                FactoryButton("OPEN DASHBOARD", style: .primary, action: openAgain)
            } else {
                FactoryButton("NOT NOW", style: .secondary, action: onClose)
                FactoryButton("INSTALL & OPEN", style: .primary, action: install)
            }
        }
    }

    private func install() {
        let connect = connectDroid && !installed
        Task {
            if await manager.install(connectDroid: connect) { onInstalled() }
        }
    }

    private func openAgain() {
        Task {
            if await manager.start() { onInstalled() }
        }
    }

    // MARK: Pieces

    private func section<Content: View>(_ index: String, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(index)
                    .font(FactoryTheme.mono(10, .semibold))
                    .foregroundColor(FactoryTheme.accent)
                Text(title)
                    .font(FactoryTheme.mono(10, .semibold))
                    .tracking(1.2)
                    .foregroundColor(FactoryTheme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Rectangle().fill(FactoryTheme.textTertiary).frame(width: 4, height: 1).offset(y: -3)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(FactoryTheme.text.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Factory button: primary inverts against the dark surface (light fill,
/// dark uppercase mono label, trailing arrow); secondary is a hairline
/// outline that warms to orange on hover.
struct FactoryButton: View {
    enum Style { case primary, secondary, quiet }
    let title: String
    let style: Style
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, style: Style, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if style == .primary { Text("→") }
            }
            .font(FactoryTheme.mono(10, .semibold))
            .tracking(1.2)
            .foregroundColor(foreground)
            .padding(.horizontal, style == .quiet ? 6 : 12)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: FactoryTheme.radius, style: .continuous).fill(fill))
            .overlay(
                RoundedRectangle(cornerRadius: FactoryTheme.radius, style: .continuous)
                    .strokeBorder(stroke, lineWidth: style == .quiet ? 0 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(style == .primary ? .defaultAction : nil)
        .onHover { inside in withAnimation(FactoryTheme.motion) { hovering = inside } }
        .pointingHandCursor()
    }

    private var foreground: Color {
        switch style {
        case .primary: return FactoryTheme.base
        case .secondary: return hovering ? FactoryTheme.accentBright : FactoryTheme.text
        case .quiet: return hovering ? FactoryTheme.text : FactoryTheme.textTertiary
        }
    }

    private var fill: Color {
        switch style {
        case .primary: return hovering ? Color.white : FactoryTheme.text
        case .secondary: return FactoryTheme.raised
        case .quiet: return .clear
        }
    }

    private var stroke: Color {
        switch style {
        case .primary: return .clear
        case .secondary: return hovering ? FactoryTheme.accent : FactoryTheme.borderStrong
        case .quiet: return .clear
        }
    }
}
