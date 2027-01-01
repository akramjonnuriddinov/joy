import JoyCore
import SwiftUI

/// Caught in the act: a small card, and the police poster it opens.
struct CaseSection: View {
    @ObservedObject var model: Model
    let found: Case
    @State private var copied = false

    var body: some View {
        if model.showsCase { open } else { card }
    }

    private var card: some View {
        HStack(spacing: 12) {
            Image(nsImage: found.drawing).resizable().scaledToFit().frame(width: 44, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(found.headline).font(.headline)
                Text(found.crime).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.toggleCase() } label: { Text("Open").frame(maxWidth: .infinity) }
                .controlSize(.small)
                .frame(width: 62)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(CardBackground())
    }

    private var open: some View {
        VStack(spacing: 10) {
            Poster(found: found).clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Button { model.followCase() } label: { Text(action).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.scanning || model.cleaning != nil)
                Button { model.dropCase() } label: { Text("Let it go").frame(maxWidth: .infinity) }
                Button { copied = Poster.copy(found) } label: { Text(copied ? "Copied" : "Copy picture").frame(maxWidth: .infinity) }
                    .help("Copies the poster, so you can paste it in a post or a message")
            }
        }
        .frame(maxWidth: .infinity)
        .onDisappear { copied = false }
    }

    private var action: String {
        guard let suspect = found.suspect else { return String(localized: "System Data") }
        return suspect.isSafe ? String(localized: "Clean…") : String(localized: "Choose…")
    }
}

/// Always looks the same, in light and dark mode, because people share it as a picture.
struct Poster: View {
    let found: Case

    static let size = CGSize(width: 320, height: 400)
    private let ink = Color(red: 0.17, green: 0.13, blue: 0.1)
    private let red = Color(red: 0.77, green: 0.14, blue: 0.11)

    var body: some View {
        VStack(spacing: 0) {
            Text("WANTED").font(.system(size: 46, weight: .black, design: .serif)).kerning(5)
            Text(found.suspect?.title ?? String(localized: "Suspect unknown")).font(.system(size: 21, weight: .bold))
            ZStack {
                lines
                Image(nsImage: found.drawing).resizable().scaledToFit().padding(.horizontal, 62).padding(.top, 14)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                stamp
            }
            .frame(height: 184)
            .padding(.top, 8)
            Text(found.crime).font(.system(size: 18, weight: .bold)).padding(.top, 12)
            Text(found.quote).font(.system(size: 14)).padding(.top, 3)
            if let record = found.record { Text(record).font(.system(size: 12, weight: .semibold)).foregroundStyle(red).padding(.top, 4) }
            Spacer(minLength: 0)
            HStack {
                Text("Caught by Joy")
                Spacer()
                Text("joyap.netlify.app")
            }
            .font(.system(size: 11, weight: .semibold))
            .opacity(0.75)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .foregroundStyle(ink)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RadialGradient(colors: [Color(red: 0.96, green: 0.91, blue: 0.8), Color(red: 0.83, green: 0.75, blue: 0.6)],
                                   center: .center, startRadius: 60, endRadius: 280))
        .environment(\.colorScheme, .light)
    }

    /// The height marks of a police photo.
    private var lines: some View {
        VStack(spacing: 0) {
            ForEach(0..<5) { _ in
                Rectangle().fill(ink.opacity(0.22)).frame(height: 1)
                Spacer(minLength: 0)
            }
            Rectangle().fill(ink).frame(height: 3)
        }
        .padding(.horizontal, -20)
    }

    @ViewBuilder private var stamp: some View {
        if found.suspect != nil {
            Text("CAUGHT").font(.system(size: 20, weight: .black)).foregroundStyle(red)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(red, lineWidth: 3))
                .rotationEffect(.degrees(-12))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 22)
                .padding(.leading, -6)
        }
    }

    /// 1080 × 1350, the size social networks show without cropping.
    @MainActor static func picture(_ found: Case) -> Data? {
        let renderer = ImageRenderer(content: Poster(found: found))
        renderer.scale = 1080 / size.width
        renderer.isOpaque = true
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    @MainActor static func copy(_ found: Case) -> Bool {
        guard let png = picture(found) else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setData(png, forType: .png)
    }
}

extension Case {
    var headline: String { suspect.map { String(localized: "Caught: \($0.title)") } ?? String(localized: "Something ate your disk") }
    var crime: String { String(localized: "Ate \(bytes.asSize) since \(Self.time(since))") }

    /// This case is part of the total.
    var record: String? { earlier.map { String(localized: "In total \($0.bytes.asSize) since \(GrowthSection.day($0.since))") } }

    /// What the suspect says about it.
    var quote: String {
        switch suspect {
        case .claude: String(localized: "“You’re absolutely right! It was me.”")
        case .nodeModules: String(localized: "“It’s not just me. There’s one in every project.”")
        case .docker: String(localized: "“I was only building.”")
        case .xcode: String(localized: "“Delete me. I’ll be back.”")
        case .archives: String(localized: "“You might need me. Someday.”")
        case .emulators: String(localized: "“You opened me once.”")
        case .simulatorSystems: String(localized: "“I’m only here for one test.”")
        case .rust: String(localized: "“Wait, I’m still compiling.”")
        case .jetbrains: String(localized: "“I’m not eating. I’m indexing.”")
        case nil: String(localized: "It isn’t one of the tools Joy knows.")
        default: String(localized: "“No comment.”")
        }
    }

    var drawing: NSImage {
        let svg = switch suspect {
        case .docker: Drawing.docker
        case .nodeModules: Drawing.node
        case .claude: Drawing.claude
        case .xcode, .archives, .deviceSupport, .simulatorSystems: Drawing.xcode
        case .emulators: Drawing.android
        default: Drawing.stranger
        }
        return NSImage(data: Data(svg.utf8)) ?? NSImage()
    }

    private static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}
