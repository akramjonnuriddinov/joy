import JoyCore
import SwiftUI

struct ToolsView: View {
    @ObservedObject var tools: Tools
    @ObservedObject var model: Model

    var body: some View {
        NavigationSplitView {
            List(Tools.Page.allCases, selection: $tools.page) { page in
                Label(page.title, systemImage: page.symbol).tag(page)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            VStack(spacing: 0) {
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let message = tools.message {
                    Divider()
                    HStack {
                        Label(message, systemImage: "info.circle").fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if let undo = tools.undo { Button("Put back") { tools.putBack(undo) } }
                        Button { tools.clearMessage() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Close")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
            .navigationTitle(tools.page?.title ?? "Joy")
            .toolbar {
                if [.map, .files, .duplicates].contains(tools.page), tools.scan != nil {
                    ToolbarItemGroup {
                        Button("Choose folder…") { tools.chooseFolder() }
                        Button { tools.startScan() } label: { Label("Scan again", systemImage: "arrow.clockwise") }
                    }
                }
            }
            .disabled(tools.deleting)
            .overlay { if tools.deleting { ProgressView() } }
        }
        .onChange(of: tools.page) { tools.clearMessage() }
    }

    @ViewBuilder private var page: some View {
        switch tools.page {
        case .map: NeedsScan(tools: tools) { MapView(tools: tools) }
        case .files: NeedsScan(tools: tools) { FilesView(files: tools.scan?.biggest ?? []) }
        case .duplicates: NeedsScan(tools: tools) { DuplicatesView(tools: tools) }
        case .apps: AppsView(tools: tools)
        case .history: HistoryView(tools: tools, model: model)
        case .access, nil: AccessView(tools: tools)
        }
    }
}

/// Reading the whole home folder takes a while and macOS may ask questions, so it starts only with a click.
private struct NeedsScan<Content: View>: View {
    @ObservedObject var tools: Tools
    @ViewBuilder let content: Content

    var body: some View {
        if tools.scanning {
            VStack(spacing: 12) {
                ProgressView()
                Text("Files so far: \(tools.counted)").monospacedDigit()
                Text("If macOS asks about a folder, Joy waits for your answer.").font(.caption).foregroundStyle(.secondary)
                Button("Stop") { tools.stopWork() }
            }
        } else if tools.scan != nil {
            content
        } else {
            VStack(spacing: 14) {
                Image(systemName: "internaldrive").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("See where your space went").font(.title2.bold())
                Text("Joy reads file names and sizes in your home folder. Nothing leaves this Mac. macOS may ask about Documents, Downloads and other apps' data: if you say no, Joy leaves those out.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
                HStack {
                    Button("Choose folder…") { tools.chooseFolder() }
                    Button("Scan my home folder") { tools.startScan(URL(fileURLWithPath: NSHomeDirectory())) }.buttonStyle(.borderedProminent)
                }
                Text("One scan is enough for the map, the biggest files and the duplicates.").font(.caption).foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}

private struct Finder: View {
    let url: URL
    var body: some View {
        Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show in Finder")
    }
}

private struct FilesView: View {
    let files: [DiskScan.File]

    var body: some View {
        if files.isEmpty {
            ContentUnavailableView("No big files here", systemImage: "doc")
        } else {
            VStack(spacing: 0) {
                List(files) { file in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Text(file.url.deletingLastPathComponent().path.shortPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .help(file.path)
                        Spacer()
                        Text(file.changed.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        Text(file.size.asSize).monospacedDigit().frame(width: 80, alignment: .trailing)
                        Finder(url: file.url)
                    }
                    .padding(.vertical, 2)
                }
                Divider()
                Text("Joy only shows these. Some belong to apps, so open the folder and check before you delete.")
                    .font(.caption).foregroundStyle(.secondary).padding(8)
            }
        }
    }
}

private struct DuplicatesView: View {
    @ObservedObject var tools: Tools
    @State private var confirming = false

    var body: some View {
        if tools.finding {
            VStack(spacing: 12) {
                ProgressView(value: min(tools.progress, 1)).frame(width: 240)
                Text("Comparing files…")
                Button("Stop") { tools.stopWork() }
            }
        } else if let groups = tools.groups {
            if groups.isEmpty {
                ContentUnavailableView("No duplicates", systemImage: "checkmark.circle", description: Text("Joy found no copies over 1 MB in your own files."))
            } else {
                VStack(spacing: 0) { list(groups); Divider(); footer }
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "doc.on.doc").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("Find files you have twice").font(.title2.bold())
                Text("Joy compares the whole contents, not only names. It looks at your own files over 1 MB, and never inside apps, code projects, the Library or hidden folders.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
                Button("Find duplicates") { tools.findDuplicates() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func list(_ groups: [Duplicates.Group]) -> some View {
        List(groups) { group in
            Section {
                ForEach(group.files) { file in
                    let frees = group.frees[file.path] ?? file.size
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(get: { tools.chosenCopies.contains(file.path) }, set: { tools.choose(file, in: group, $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(file.url.deletingLastPathComponent().path.shortPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            .help(file.path)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(!tools.canChoose(file, in: group))
                        Spacer()
                        if frees < file.size / 2 { Text("Shares its space: frees \(frees.asSize)").font(.caption).foregroundStyle(.secondary) }
                        Text(file.changed.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        Finder(url: file.url)
                    }
                }
            } header: {
                Text("\(group.files.count) × \(group.length.asSize)").monospacedDigit()
            }
        }
    }

    private var footer: some View {
        HStack {
            Button(tools.chosenCopies.isEmpty ? "Select copies, keep the oldest" : "Select none") { tools.chooseCopies(tools.chosenCopies.isEmpty) }
            Spacer()
            Text("One file of each group always stays.").font(.caption).foregroundStyle(.secondary)
            if confirming {
                Text("Move \(tools.copiesFree.asSize) to the Trash?")
                Button("Cancel") { confirming = false }
                Button("Move to Trash", role: .destructive) { confirming = false; tools.deleteCopies() }
            } else {
                Button("Delete \(tools.chosenCopies.count) (\(tools.copiesFree.asSize))") { confirming = true }.disabled(tools.chosenCopies.isEmpty)
            }
        }
        .padding(12)
        .onChange(of: tools.chosenCopies) { confirming = false }
    }
}

private struct AppsView: View {
    @ObservedObject var tools: Tools
    @AppStorage("appOrder") private var order = "size"
    @State private var confirming = false

    private var apps: [Apps.Installed] {
        switch order {
        case "used": tools.apps.sorted { ($0.lastUsed ?? .distantPast, $1.name) < ($1.lastUsed ?? .distantPast, $0.name) }
        case "name": tools.apps
        default: tools.apps.sorted { ($0.size, $1.name) > ($1.size, $0.name) }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Picker("Sort by", selection: $order) {
                        Text("Size").tag("size"); Text("Not used the longest").tag("used"); Text("Name").tag("name")
                    }
                    .fixedSize()
                    Spacer()
                    if tools.measuringApps { ProgressView().controlSize(.small) }
                }
                .padding(10)
                List(apps, selection: Binding(get: { tools.app?.id }, set: { id in
                    // After the list has finished its own update.
                    Task { confirming = false; tools.show(tools.apps.first { $0.id == id }) }
                })) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).lineLimit(1)
                            Text(app.lastUsed.map { String(localized: "Last used \($0.formatted(date: .abbreviated, time: .omitted))") } ?? String(localized: "macOS doesn't know when you used it"))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if app.size > 0 { Text(app.size.asSize).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    .tag(app.id)
                }
            }
            .frame(minWidth: 280, maxWidth: 360)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { tools.loadApps() }
    }

    @ViewBuilder private var detail: some View {
        if let app = tools.app {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 48, height: 48).accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(app.name).font(.title2.bold())
                        Text(verbatim: "\(app.version)  \(app.url.path.shortPath)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                if let locked = app.locked {
                    Label(locked, systemImage: "lock").foregroundStyle(.secondary)
                    if tools.apps.contains(where: { $0.id == app.id }) { Button("Look again") { tools.loadApps() } }
                    Spacer()
                } else if let files = tools.leftovers {
                    if files.isEmpty {
                        Text("Joy found no other files of this app.").foregroundStyle(.secondary)
                        Spacer()
                    } else {
                        Text("Files it leaves behind").font(.headline)
                        List(files) { file in
                            HStack {
                                Toggle(isOn: Binding(get: { tools.chosenLeftovers.contains(file.id) },
                                                     set: { if $0 { tools.chosenLeftovers.insert(file.id) } else { tools.chosenLeftovers.remove(file.id) }; confirming = false })) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(file.url.path.shortPath).lineLimit(1).truncationMode(.middle).help(file.url.path)
                                        if !file.isSure { Text("Check first: other apps may use it, or it holds your work").font(.caption).foregroundStyle(.orange) }
                                    }
                                }
                                .toggleStyle(.checkbox)
                                Spacer()
                                Text(file.size?.asSize ?? String(localized: "size hidden")).monospacedDigit().foregroundStyle(.secondary)
                                Finder(url: file.url)
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        if confirming {
                            Text("Move \(tools.appFrees.asSize) to the Trash?")
                            Button("Cancel") { confirming = false }
                            Button("Move to Trash", role: .destructive) { confirming = false; tools.removeApp() }
                        } else {
                            Button("Remove \(app.name) (\(tools.appFrees.asSize))") { confirming = true }
                        }
                    }
                } else {
                    ProgressView()
                    Spacer()
                }
            }
            .padding(16)
        } else {
            ContentUnavailableView("Choose an app", systemImage: "app.dashed", description: Text("Joy shows the files it leaves behind, and moves only what you tick to the Trash."))
        }
    }
}

private struct HistoryView: View {
    @ObservedObject var tools: Tools
    @ObservedObject var model: Model
    @State private var copied = false

    var body: some View {
        if model.journal.entries.isEmpty {
            ContentUnavailableView("Nothing cleaned yet", systemImage: "sparkles", description: Text("Everything you clean with Joy from now on is listed here."))
        } else {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.journal.total.asSize).font(.system(size: 34, weight: .bold)).monospacedDigit()
                    Text("cleaned with Joy").foregroundStyle(.secondary)
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(String(localized: "I cleaned \(model.journal.total.asSize) from my Mac with Joy: https://joyap.netlify.app/?ref=joy"), forType: .string)
                    }
                    .help("Copies one sentence to share")
                }
                .padding(16)
                Divider()
                List(model.journal.entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title)
                            Text(entry.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if entry.canPutBack {
                            Button("Put back") { tools.putBack(entry.id) }.controlSize(.small)
                                .help(entry.trashed.map(\.from.path.shortPath).joined(separator: "\n"))
                        }
                        Text(entry.bytes.asSize).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

private struct AccessView: View {
    @ObservedObject var tools: Tools
    @State private var hasAll = Access.hasFullDiskAccess

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label(hasAll ? "Joy has Full Disk Access" : "macOS keeps some folders private", systemImage: hasAll ? "checkmark.circle.fill" : "lock.circle")
                    .font(.title2.bold())
                Text(hasAll ? "Joy can measure everything in your home folder."
                            : "Joy works without more access. But the map and System Data leave out what macOS hides, such as Mail, Messages and the Trash.")
                    .foregroundStyle(.secondary)
                if !hasAll {
                    Text("To let Joy see everything: open Full Disk Access, turn on Joy, then open Joy again. After an update, macOS may ask you to do this again.").foregroundStyle(.secondary)
                    HStack {
                        Button("Open Full Disk Access") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }
                        Button("Look again") { hasAll = Access.hasFullDiskAccess }
                    }
                }
                Divider()
                if let scan = tools.scan {
                    Text(scan.blocked.isEmpty ? "The last scan could read every folder." : "Folders the last scan couldn't read: \(scan.blocked.count)").font(.headline)
                    ForEach(scan.blocked.prefix(200), id: \.self) { Text($0.shortPath).font(.callout.monospaced()).textSelection(.enabled) }
                } else {
                    Text("After a scan of the disk map, the folders Joy couldn't read are listed here.").foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .onAppear { hasAll = Access.hasFullDiskAccess }
    }
}
