import PhotosUI
import ShelfKit
import SwiftUI

/// Makes icon pictures.
enum IconArt {
    static let symbols = ["gamecontroller.fill", "play.fill", "music.note", "camera.fill", "car.fill", "house.fill", "book.fill", "cart.fill", "fork.knife", "bolt.fill", "star.fill", "heart.fill", "message.fill", "wrench.adjustable.fill", "externaldrive.fill", "globe"]
    static let colours: [Color] = Look.tiles + [Color(red: 0.13, green: 0.15, blue: 0.21), Color(red: 0.75, green: 0.18, blue: 0.20)]

    /// The middle square of a picture, with no see-through parts, which iOS would show as black.
    static func square(_ image: UIImage, side: CGFloat) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).pngData { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let k = side / min(image.size.width, image.size.height), w = image.size.width * k, h = image.size.height * k
            image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }

    static func symbol(_ name: String, on colour: Color) -> Data? {
        let side: CGFloat = 256, f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        guard let s = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 120, weight: .semibold))?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).pngData { c in
            UIColor(colour).setFill(); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let k = min(1, 150 / max(s.size.width, s.size.height)), w = s.size.width * k, h = s.size.height * k
            s.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }

    /// Every size iOS asks for.
    static func pictures(_ icon: Data) -> [String: Data]? {
        guard let i = UIImage(data: icon) else { return nil }
        var all: [String: Data] = [:]
        for s in Dress.sizes { all[s.name] = square(i, side: CGFloat(s.side)) }
        return all.count == Dress.sizes.count ? all : nil
    }
}

struct Picture: View {
    var data: Data
    var side: CGFloat
    var body: some View {
        if let i = UIImage(data: data) { Image(uiImage: i).resizable().scaledToFill().frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)).accessibilityHidden(true) }
    }
}

/// Changes what an app is called and how it looks on your Home Screen.
struct NameIconView: View {
    var id: String
    var name: String
    /// The library upload to install again, or the file being looked at.
    var build: Build?
    var info: IpaInfo?
    var installed: () -> Void = {}
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @Environment(\.accent) private var accent
    @State private var typed = ""
    @State private var icon: Data?
    @State private var photo: PhotosPickerItem?
    @State private var drawing = false
    @State private var colour = 0
    @State private var symbol: String?
    @State private var ready = false

    private var shown: String { let t = typed.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? name : t }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 20) {
                        sample(name) { original(64) }
                        Image(systemName: "arrow.right").foregroundColor(Look.soft).frame(height: 64).accessibilityHidden(true)
                        sample(shown) { if let icon { Picture(data: icon, side: 64) } else { original(64) } }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Name").font(.footnote).foregroundColor(Look.soft)
                        TextField(name, text: $typed).submitLabel(.done).autocorrectionDisabled().accessibilityLabel("Name on the Home Screen").frame(minHeight: 32)
                    }
                    .padding(14).panel()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Icon").font(.footnote).foregroundColor(Look.soft)
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 4) {
                            PhotosPicker(selection: $photo, matching: .images) { choice("Photos", "photo") }
                            Button { FilePicker.shared.show([.image], many: false) { if let u = $0.first { use(try? Data(contentsOf: u)) } } } label: { choice("Files", "folder") }
                            Button { withAnimation { drawing.toggle() }; if drawing && symbol == nil { symbol = IconArt.symbols[0]; draw() } } label: { choice("Colour and symbol", "paintpalette") }
                            Button { icon = nil; symbol = nil; drawing = false } label: { choice("Original", "arrow.counterclockwise") }
                        }
                        .buttonStyle(.plain)
                        if drawing { palette }
                    }
                    .padding(14).panel()

                    if let build {
                        Button(model.extras.icons[id] == icon && !model.extras.needsDressing(build) ? "Save and reinstall" : "Save and install") { save(); model.install(build); close(); installed() }
                            .buttonStyle(Wide()).disabled(build.ticket == nil || model.isBusy(build))
                    }
                    Text("Used every time you install or update \(name). " + (build == nil ? "" : "A new icon goes inside the app, so App Installer gets the file, changes it and uploads it again. Your data in the app stays.")).font(.footnote).foregroundColor(Look.soft)
                }
                .padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Look.night.ignoresSafeArea())
            .navigationTitle("Name and icon").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); close() } }
            }
            .onAppear { if !ready { ready = true; typed = model.extras.options[id]?.name ?? ""; icon = model.extras.icons[id] } }
            .onChange(of: photo) { p in Task { use(try? await p?.loadTransferable(type: Data.self)) } }
            .alert(model.note ?? "", isPresented: Binding { model.note != nil } set: { if !$0 { model.note = nil } }) { Button("OK") {} }
        }
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 6) {
                ForEach(IconArt.colours.indices, id: \.self) { i in
                    Button { colour = i; draw() } label: { Circle().fill(IconArt.colours[i]).frame(width: 32, height: 32).overlay { if i == colour { Circle().stroke(.white, lineWidth: 2) } }.frame(width: 44, height: 44) }
                        .accessibilityLabel("Colour \(i + 1)").accessibilityAddTraits(i == colour ? .isSelected : [])
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 6) {
                ForEach(IconArt.symbols, id: \.self) { s in
                    Button { symbol = s; draw() } label: { Image(systemName: s).font(.title3).foregroundColor(s == symbol ? accent : .white).frame(width: 44, height: 44).background(s == symbol ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 10)) }
                        .accessibilityLabel(s.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " ")).accessibilityAddTraits(s == symbol ? .isSelected : [])
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func sample<V: View>(_ name: String, @ViewBuilder _ icon: () -> V) -> some View {
        VStack(spacing: 7) { icon(); Text(name).font(.caption).multilineTextAlignment(.center).lineLimit(2) }.frame(width: 96)
    }
    @ViewBuilder private func original(_ side: CGFloat) -> some View { if let build { Icon(build: build, side: side) } else { FileIcon(info: info, side: side) } }
    private func choice(_ name: String, _ image: String) -> some View {
        HStack(spacing: 10) { Image(systemName: image).foregroundColor(accent).frame(width: 24); Text(name).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading) }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }

    private func draw() { if let symbol { icon = IconArt.symbol(symbol, on: IconArt.colours[colour]) } }
    private func use(_ d: Data?) {
        guard let d else { return }
        guard let i = UIImage(data: d), let s = IconArt.square(i, side: 256) else { model.note = "That picture can't be used. Try another one."; return }
        icon = s; symbol = nil; drawing = false
    }
    private func save() {
        var o = model.extras.options[id] ?? InstallOptions(), x = model.extras
        o.name = shown == name ? "" : shown
        x.options[id] = o.isPlain ? nil : o
        x.icons[id] = icon
        model.extras = x
    }
}
