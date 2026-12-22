import SwiftUI

struct DisplayProfileChooser: View {
    @ObservedObject var editor: DisplayProfileEditor
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: "Display profiles", symbol: "display.2",
                        detail: "\(editor.needsRefresh ? "Last reported" : "In use") · \(DisplayProfile.summary(for: editor.current))")
            Picker("Profile source", selection: $editor.mode) {
                Text("Presets").tag(DisplayProfileEditor.Mode.presets)
                Text("Custom EDID").tag(DisplayProfileEditor.Mode.custom)
            }
            .pickerStyle(.segmented).labelsHidden().disabled(editor.working)

            Group {
                switch editor.mode {
                case .presets: presets
                case .custom: custom
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .disabled(editor.working)

            if let message = editor.message {
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if editor.needsRefresh {
                        Button("Refresh") { Task { await editor.refresh() } }.disabled(editor.working)
                    }
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text("Applying may briefly interrupt video.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if editor.working { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(editor.working)
                Button("Apply Profile") {
                    Task { if await editor.apply() { dismiss() } }
                }
                .buttonStyle(.borderedProminent).disabled(!editor.canApply)
            }
        }
        .padding(22).frame(width: 554, height: 478)
        .interactiveDismissDisabled(editor.working)
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search resolution, refresh rate, or display", text: $editor.query)
                    .textFieldStyle(.plain).accessibilityLabel("Search display profiles")
                if !editor.query.isEmpty {
                    Button { editor.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear profile search")
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))

            let profiles = editor.visibleProfiles
            Table(profiles, selection: $editor.selection) {
                TableColumn("Resolution") { profile in
                    HStack(spacing: 8) {
                        Text(profile.resolution).monospacedDigit()
                        if profile.id == editor.activeID {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                .accessibilityLabel("In use").help("In use on the KVM")
                        }
                    }
                }.width(min: 155, ideal: 188)
                TableColumn("Refresh rate") { Text($0.refresh).monospacedDigit() }.width(min: 82, ideal: 90)
                TableColumn("Display", value: \.manufacturer)
            }
            .accessibilityLabel("Display presets")
            .overlay {
                if profiles.isEmpty {
                    ContentUnavailableView.search(text: editor.query)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var custom: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("EDID data").font(.headline)
            TextEditor(text: $editor.draft)
                .font(.system(.callout, design: .monospaced)).disableAutocorrection(true)
                .scrollContentBackground(.hidden).padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.quaternary))
                .accessibilityLabel("Custom EDID data")
            switch editor.custom {
            case .success(let value):
                Label("\(value.bytes.count) bytes · Valid EDID", systemImage: "checkmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            case .failure(let issue):
                Text(issue.localizedDescription).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
