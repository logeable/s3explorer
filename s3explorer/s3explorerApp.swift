//
//  s3explorerApp.swift
//  s3explorer
//
//  Created by 李小龙 on 2026/5/18.
//

import SwiftUI
import AppKit

@main
struct s3explorerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About s3explorer") {
                    AppAboutPanel.show()
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = AppIconProvider.bundleIcon() {
            NSApplication.shared.applicationIconImage = icon
        }
    }
}

@MainActor
private enum AppAboutPanel {
    static func show() {
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if let icon = AppIconProvider.bundleIcon() {
            options[.applicationIcon] = icon
        }
        NSApplication.shared.orderFrontStandardAboutPanel(options: options)
    }
}

private enum AppIconProvider {
    static func bundleIcon() -> NSImage? {
        Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) }
    }
}
