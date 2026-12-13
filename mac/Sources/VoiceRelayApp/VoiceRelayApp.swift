import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct VoiceRelayApplication: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            PopoverView().environmentObject(state)
        } label: {
            // 始终渲染图标：点击菜单栏图标 = 打开弹窗，异常时另开设置页属于意外行为。
            Image(systemName: menuIcon)
                .renderingMode(.template)
        }
        .menuBarExtraStyle(.window)

        Window("VoiceRelay 设置", id: "settings") {
            SettingsView().environmentObject(state)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("欢迎使用 VoiceRelay", id: "onboarding") {
            OnboardingView().environmentObject(state)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }

    /// 权限还没刷新（key 为空）时不报异常，避免启动瞬间闪一个假警告。
    private var needsAttention: Bool {
        if !state.modelLoading && state.snapshot.model == "未加载" { return true }
        if let status = state.permissions["accessibility"], status != .granted { return true }
        return false
    }

    /// 图标与 AppIcon 保持同一套麦克风符号：空心 = 未连接，实心 = 已连接，
    /// 三角形 = 需要处理，砂漏 = 模型加载中。比原来那个几乎看不见的细圆环好辨认得多。
    private var menuIcon: String {
        if state.modelLoading { return "hourglass" }
        if needsAttention { return "exclamationmark.triangle.fill" }
        if state.snapshot.connected { return "mic.fill" }
        return "mic"
    }
}
