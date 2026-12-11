import MonitorCore
import CoreImage.CIFilterBuiltins
import MonitorHost
import SwiftUI

// Standard SwiftUI controls (keyboard and VoiceOver come for free). Texts come from the presentation types.

private struct PrefRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label).foregroundStyle(.secondary).frame(width: 140, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) { content }
            Spacer(minLength: 0)
        }
    }
}

/// UI language, read from the system once at launch.
private let tr = Strings.current

struct GeneralPane: View {
    let model: PreferencesModel

    var body: some View {
        let g = model.general
        VStack(alignment: .leading, spacing: 18) {
            PrefRow(label: tr(.rowStartup)) {
                Toggle(tr(.menuLoginStart), isOn: Binding(get: { g.loginChecked }, set: { _ in model.onToggleLogin() }))
                Text(g.loginHint).font(.callout).foregroundStyle(.secondary)
            }
            PrefRow(label: tr(.rowScreenRecording)) {
                HStack(spacing: 6) {
                    Image(systemName: g.permissionGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(g.permissionGranted ? Color.green : Color.orange)
                        .accessibilityHidden(true)
                    Text(g.permissionLine)
                }
                if g.canOpenScreenRecordingSettings {
                    Button(g.openSettingsTitle) { model.onOpenScreenRecordingSettings() }
                }
            }
            PrefRow(label: tr(.rowMonitor)) {
                Text(g.monitorLine)
                if let id = g.fixableDisplayID {
                    Button(g.fixTitle) { model.onFixMonitor(id) }
                }
            }
            PrefRow(label: tr(.rowFirstSteps)) {
                Button(tr(.showFirstSteps)) { model.onShowFirstSteps() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct DevicesPane: View {
    let model: PreferencesModel

    var body: some View {
        let rows = model.deviceRows
        VStack(alignment: .leading, spacing: 12) {
            if rows.isEmpty {
                Text(DevicePreferences.emptyLine(tr)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows) {
                    TableColumn(tr(.columnDevice), value: \.title)
                    TableColumn(DevicePreferences.lastSeenColumn(tr)) { row in
                        if row.connected {
                            HStack(spacing: 6) {
                                Circle().fill(Color.green).frame(width: 8, height: 8).accessibilityHidden(true)
                                Text(row.lastAccess)
                            }
                        } else {
                            Text(row.lastAccess)
                        }
                    }
                    TableColumn(tr(.columnIP), value: \.ip)
                    TableColumn("") { row in
                        Button(row.forgetTitle) { model.onForget(row.deviceId) }
                            .accessibilityLabel(tr(.forgetNamed, row.title))
                    }
                    .width(90)
                }
            }
            HStack {
                Button(DevicePreferences.pairTitle(tr)) { model.pairRequested() }
                    .disabled(!model.canPairNew)
                Text(model.pairHintShown ? tr(.pairHintMenu) : DevicePreferences.forgetHint(tr))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

/// QR code of the server address (`CIQRCodeGenerator`), scaled without smoothing so the modules stay sharp.
private func qrImage(for text: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    let rep = NSCIImageRep(ciImage: scaled)
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    return image
}

struct NetworkPane: View {
    let model: PreferencesModel

    var body: some View {
        let n = model.network
        VStack(alignment: .leading, spacing: 18) {
            PrefRow(label: tr(.rowAddress)) {
                Text(n.addressLine).bold().textSelection(.enabled)
                if let payload = n.qrPayload, let image = qrImage(for: payload) {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 140, height: 140)
                        .accessibilityLabel(tr(.qrLabel))
                }
            }
            PrefRow(label: tr(.rowNetwork)) { Text(n.networkLine) }
            PrefRow(label: tr(.rowCertificate)) {
                HStack(spacing: 6) {
                    if n.certificateNeedsRenewal {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange).accessibilityHidden(true)
                    }
                    Text(n.certificateLine)
                }
                Button(n.exportTitle) { model.onExportCA() }.disabled(!n.canExportCA)
                if n.certificateNeedsRenewal {
                    Text(n.renewHint).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct AboutPane: View {
    // No @State: the SwiftUI macro plugin is not available to `swift build`; the model holds the flag.
    let model: PreferencesModel

    var body: some View {
        let info = Bundle.main.infoDictionary
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(AboutPreferences.appName).font(.title.bold())
                Text(AboutPreferences.versionLine(
                    version: info?["CFBundleShortVersionString"] as? String, build: info?["CFBundleVersion"] as? String, strings: tr))
                    .foregroundStyle(.secondary)
                Text(AboutPreferences.tagline(tr))
                Text(AboutPreferences.origin(tr)).font(.callout).foregroundStyle(.secondary)
                Button(AboutPreferences.licensesTitle(tr)) { model.licensesShown = true }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: Binding(get: { model.licensesShown }, set: { model.licensesShown = $0 })) {
            VStack(alignment: .leading, spacing: 10) {
                Text(AboutPreferences.licensesTitle(tr)).font(.headline)
                ForEach(AboutPreferences.licenses) { item in
                    HStack { Text(item.name).bold(); Spacer(); Text(item.license).foregroundStyle(.secondary) }
                }
                HStack { Spacer(); Button(tr(.close)) { model.licensesShown = false }.keyboardShortcut(.defaultAction) }
            }
            .padding(20).frame(width: 360)
        }
    }
}

struct PreferencesRoot: View {
    let model: PreferencesModel
    var body: some View {
        TabView {
            GeneralPane(model: model).tabItem { Label(tr(.tabGeneral), systemImage: "gearshape") }
            DevicesPane(model: model).tabItem { Label(tr(.tabDevices), systemImage: "ipad.landscape") }
            NetworkPane(model: model).tabItem { Label(tr(.tabNetwork), systemImage: "network") }
            AboutPane(model: model).tabItem { Label(tr(.tabAbout), systemImage: "info.circle") }
        }
        .frame(minWidth: 560, minHeight: 340)
    }
}

struct FirstStepsView: View {
    let model: PreferencesModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(FirstSteps.heading(tr)).font(.title2.bold())
                    Text(FirstSteps.subheading(tr)).foregroundStyle(.secondary)
                }
            }
            ForEach(model.steps) { step in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(step.done ? Color.green : Color.secondary)
                        .accessibilityLabel(step.done ? tr(.stepDone) : tr(.stepPending))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).bold()
                        if !step.detail.isEmpty { Text(step.detail).font(.callout).foregroundStyle(.secondary) }
                        if let title = step.actionTitle, let action = step.action {
                            Button(title) { perform(action) }.padding(.top, 2)
                                .disabled(action == .exportCA && !model.caFileExists)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(FirstSteps.laterTitle(tr), action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func perform(_ action: FirstStepAction) {
        switch action {
        case .openScreenRecordingSettings: model.onOpenScreenRecordingSettings()
        case .fixMonitorResolution(let id): model.onFixMonitor(id)
        case .exportCA: model.onExportCA()
        }
    }
}
