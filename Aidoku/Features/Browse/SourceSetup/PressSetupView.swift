import SwiftUI

/// Adds a newspaper to the sources.
struct PressSetupView: View {
    @EnvironmentObject private var path: NavigationCoordinator
    @State private var name = ""
    @State private var address = ""
    @State private var channels: [PressChannel] = []
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        Form {
            Section {
                TextField("https://", text: $address)
                    .textInputAutocapitalization(.never).disableAutocorrection(true).keyboardType(.URL)
                Button("PRESS_FIND_FEEDS", action: find).disabled(busy || PressDiscovery.url(address) == nil)
                if busy { ProgressView() }
                if !message.isEmpty { Text(message).foregroundColor(.secondary) }
            } footer: {
                Text("PRESS_SOURCE_INFO")
            }
            if !channels.isEmpty {
                Section("NAME") { TextField("NAME", text: $name) }
                Section("PRESS_FEEDS") {
                    ForEach($channels) { $channel in
                        VStack(alignment: .leading) {
                            TextField("NAME", text: $channel.title)
                            Text(channel.id).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        }
                    }
                    .onDelete { channels.remove(atOffsets: $0) }
                }
                Button("ADD") {
                    busy = true
                    Task {
                        defer { busy = false }
                        if await SourceManager.shared.createCustomSource(.press(name: trimmed, channels: channels)) == nil {
                            message = NSLocalizedString("SPACE_FAILED")
                        } else {
                            path.dismiss()
                        }
                    }
                }.disabled(busy || trimmed.isEmpty)
            }
        }
        .navigationTitle("PRESS_SOURCE")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func find() {
        guard let url = PressDiscovery.url(address) else { return }
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                let found = try await PressDiscovery.channels(at: url).filter { new in !channels.contains { $0.id == new.id } }
                channels += found
                if name.isEmpty { name = (url.host ?? "").replacingOccurrences(of: "www.", with: "") }
                message = found.isEmpty ? NSLocalizedString("PRESS_NO_FEED") : ""
            } catch {
                message = NSLocalizedString("SPACE_FAILED")
            }
        }
    }
}
