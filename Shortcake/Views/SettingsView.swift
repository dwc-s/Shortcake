// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            SyncSettings()
                .tabItem { Label("Sync", systemImage: "icloud") }
            BlockedAppsSettings()
                .tabItem { Label("Blocked Apps", systemImage: "nosign") }
            BackupSettings()
                .tabItem { Label("Backup", systemImage: "externaldrive") }
        }
        .frame(minWidth: 480, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(AppController.self) private var controller
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private static let systemSounds: [String] = {
        let folder = URL(filePath: "/System/Library/Sounds")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }()

    var body: some View {
        @Bindable var store = controller.store
        Form {
            Section {
                if controller.permissions.isTrusted {
                    Label("Shortcake can work in other apps.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Label("Accessibility permission is off.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open System Settings") { controller.permissions.openSystemSettings() }
                    }
                }
                Toggle("Start Shortcake when you log in", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            NSLog("Shortcake: login item change failed: \(error)")
                        }
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
            }

            Section {
                Toggle("Suggest macros while typing", isOn: $store.settings.showSuggestions)
            } header: {
                Text("Suggestions")
            } footer: {
                Text("When the start of a word matches the abbreviations of two or more macros, a list appears under the text cursor. ↑↓ choose, Tab inserts, Esc dismisses.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Sound") {
                Toggle("Play a sound when a macro fires", isOn: $store.settings.playSound)
                HStack {
                    Picker("Sound", selection: $store.settings.soundName) {
                        ForEach(Self.systemSounds, id: \.self) { Text($0).tag($0) }
                    }
                    Button {
                        controller.runner.playSound()
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .help("Play")
                }
                .disabled(!store.settings.playSound)
            }

            Section {
                LabeledContent("Shortcut") {
                    ShortcutRecorder(combo: $store.settings.quickSearchShortcut)
                }
                if controller.quickSearchShortcutUnavailable {
                    Label("Another app is already using this shortcut.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Quick Search")
            } footer: {
                Text("Opens a search box anywhere. Type part of a macro's name and press Return to insert it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                FormatField(title: "{date}", format: $store.settings.dateFormat)
                FormatField(title: "{time}", format: $store.settings.timeFormat)
            } header: {
                Text("Date and Time")
            } footer: {
                Text("Codes: yyyy year, MM month, MMM short month name, d day, EEEE weekday, h hour, mm minutes, a AM/PM.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }
}

private struct FormatField: View {
    let title: String
    @Binding var format: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, text: $format)
                    .labelsHidden()
                    .font(.body.monospaced())
                    .frame(width: 160)
                // The title is the fill-in itself, so this shows what it inserts with this format.
                Text(Template.render(title, context: TemplateContext(dateFormat: format, timeFormat: format)).full)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 140, alignment: .leading)
            }
        }
    }
}

// MARK: - Sync

private struct SyncSettings: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        let sync = controller.sync
        Form {
            Section {
                Toggle("Sync with iCloud Drive", isOn: Binding(get: { sync.isEnabled }, set: { sync.isEnabled = $0 }))
                statusRow(sync.status)
                if sync.isEnabled, let folder = ICloudSync.folderURL {
                    HStack {
                        Button("Sync Now") { sync.syncNow() }
                        Button("Show in Finder") {
                            if let file = ICloudSync.fileURL, FileManager.default.fileExists(atPath: file.path) {
                                NSWorkspace.shared.activateFileViewerSelecting([file])
                            } else {
                                NSWorkspace.shared.open(folder)
                            }
                        }
                        Spacer()
                    }
                }
            } header: {
                Text("iCloud")
            } footer: {
                Text("Turn this on on each Mac you use. Macros, groups and settings are kept in iCloud Drive › Shortcake; if a macro is changed on two Macs, the newest change wins. Start-at-login is set separately on each Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func statusRow(_ status: ICloudSync.Status) -> some View {
        switch status {
        case .off:
            EmptyView()
        case .unavailable:
            Label("iCloud Drive is off on this Mac. Turn it on in System Settings › Apple Account › iCloud.",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .waitingForDownload:
            Label("Downloading from iCloud…", systemImage: "icloud.and.arrow.down")
                .foregroundStyle(.secondary)
        case .syncing:
            Label("Syncing…", systemImage: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
        case .synced(let date):
            Label("Up to date (last checked \(date.formatted(date: .omitted, time: .shortened)))",
                  systemImage: "checkmark.icloud")
                .foregroundStyle(.secondary)
        case .failed(let message):
            Label("Sync problem: \(message)", systemImage: "exclamationmark.icloud")
                .foregroundStyle(.orange)
        }
    }
}

// MARK: - Blocked apps

private struct BlockedAppsSettings: View {
    @Environment(AppController.self) private var controller

    private var blocked: [BlockedApp] { controller.store.settings.blockedApps }

    var body: some View {
        Form {
            Section {
                if blocked.isEmpty {
                    Text("No blocked apps. Macros work everywhere.")
                        .foregroundStyle(.secondary)
                }
                ForEach(blocked) { app in
                    HStack {
                        Image(nsImage: icon(for: app.bundleID))
                            .resizable()
                            .frame(width: 20, height: 20)
                        Text(app.name)
                        Spacer()
                        Button {
                            controller.store.settings.blockedApps.removeAll { $0.bundleID == app.bundleID }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Unblock \(app.name)")
                    }
                }
            } header: {
                Text("Blocked Apps")
            } footer: {
                Text("Abbreviations and shortcuts are switched off while one of these apps is in front.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Menu("Add Running App") {
                        ForEach(runningApps, id: \.bundleID) { app in
                            Button(app.name) { add(app) }
                        }
                    }
                    .fixedSize()
                    Button("Choose App…", action: chooseApp)
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
    }

    private var runningApps: [BlockedApp] {
        let blockedIDs = Set(blocked.map(\.bundleID))
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> BlockedApp? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, !blockedIDs.contains(id) else { return nil }
            return BlockedApp(bundleID: id, name: app.localizedName ?? id)
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func add(_ app: BlockedApp) {
        guard !blocked.contains(where: { $0.bundleID == app.bundleID }) else { return }
        controller.store.settings.blockedApps.append(app)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Block"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            add(BlockedApp(bundleID: id, name: name))
        }
    }

    private func icon(for bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }
}

// MARK: - Backup

private struct BackupSettings: View {
    @Environment(AppController.self) private var controller
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Button("Export Macros…", action: exportMacros)
                    Button("Import Macros…", action: importMacros)
                    Spacer()
                }
                if let message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Export saves all groups and macros to a file. Import can add them to what you have, or replace it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Show Data Folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([MacroStore.folder.appending(path: "library.json")])
                }
            }
        }
        .formStyle(.grouped)
    }

    private func exportMacros() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Shortcake Macros.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try controller.store.exportData().write(to: url, options: .atomic)
            message = "Exported \(controller.store.macros.count) macros."
        } catch {
            message = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importMacros() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let library: LibraryFile
        do {
            library = try JSONDecoder().decode(LibraryFile.self, from: Data(contentsOf: url))
        } catch {
            message = "That file isn't a Shortcake export."
            return
        }

        let alert = NSAlert()
        alert.messageText = "Import \(library.macros.count) macros?"
        alert.informativeText = "Add them to your current macros, or replace all of your current macros with them."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Replace All")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            controller.store.importLibrary(library, replacing: false)
            message = "Added \(library.macros.count) macros."
        case .alertSecondButtonReturn:
            controller.store.importLibrary(library, replacing: true)
            message = "Replaced your macros with \(library.macros.count) imported ones."
        default:
            break
        }
    }
}
