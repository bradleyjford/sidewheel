// The window that explains the permission Sidewheel needs, shown at launch while it's missing.

import Cocoa
import SwiftUI

@MainActor
func makeSetupWindow() -> NSWindow {
    let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView()))
    window.title = "Set Up Sidewheel"
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    window.center()
    return window
}

struct SetupView: View {
    @ObservedObject private var status = SetupStatus.shared

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80)
                .accessibilityHidden(true)
            if status.control == .allowed {
                ready
            } else {
                permissionNeeded
            }
        }
        .padding(28)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var permissionNeeded: some View {
        let limited = status.control == .limited
        Text(limited ? "Sidewheel needs its permission changed" : "Sidewheel needs your permission")
            .font(.title2.bold())
        Text(
            limited
                ? "It was added with Choose Apps, which isn't enough for its actions to work."
                : "macOS has to allow it before it can handle your mouse's buttons and wheels. It doesn't monitor what you type, read your files or connect to the internet."
        )
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        Link("What Sidewheel can access", destination: Links.security)

        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(ControlPermission.current.steps(limited: limited).enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(LocalizedStringKey(step))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)

        HStack {
            Button("Quit Sidewheel") { NSApp.terminate(nil) }
            Spacer()
            Button("Open System Settings") { status.openControlSettings() }
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var ready: some View {
        Text("Sidewheel is ready").font(.title2.bold())
        Text(
            status.mouseConnected
                ? "Choose what your mouse's buttons do in Settings. You can open it at any time from Sidewheel's icon in the menu bar."
                : "Connect your Logitech mouse, and Sidewheel's icon appears in the menu bar. It stays hidden while no mouse is connected."
        )
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        HStack {
            Button("Settings…") { NSApp.sendAction(#selector(AppDelegate.openSettings), to: nil, from: nil) }
            Spacer()
            Button("Done") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut(.defaultAction)
        }
    }
}
