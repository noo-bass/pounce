import AppKit
import SwiftUI

/// Pounce on screen: a cat on its cloud bed at the top of the screen, talking in a cloud bubble,
/// and a paw that does the pointing and clicking.
struct PounceView: View {
    let state: PointerState
    private let pawSize: CGFloat = 44
    private let pawTip = CGPoint(x: 0.199, y: 0.097) // where the fingertip is in paw-pointing.png, from prepare_assets.py

    var body: some View {
        ZStack(alignment: .topLeading) {
            CatPerch(state: state)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.top, 36) // just under the menu bar

            Artwork.image(state.isPawOpen ? "paw-open" : "paw-pointing")
                .resizable()
                .frame(width: pawSize, height: pawSize)
                .offset(x: state.position.x - pawTip.x * pawSize, y: state.position.y - pawTip.y * pawSize)
                .animation(.spring(duration: 0.35), value: state.position)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The cat on its bed, with the bubble coming out of its mouth.
private struct CatPerch: View {
    let state: PointerState
    private let bedSize = CGSize(width: 188, height: 125)
    private let sittingSize = CGSize(width: 100, height: 104)
    private let lyingSize = CGSize(width: 100, height: 91)
    private let bedDrop: CGFloat = 34 // how far below the cat's top the bed starts, so the cat sits in it
    private var sittingCatLeft: CGFloat { (bedSize.width - sittingSize.width) / 2 - 5 }
    // From prepare_assets.py, as shares of the sitting cat: where its mouth's upper lip is, and how wide the mouth images
    // are. Each mouth image has its upper lip mouthLipPad of the way down, so open mouths hang down like a jaw.
    private let mouthCentreX: CGFloat = 0.468
    private let mouthTopY: CGFloat = 0.409
    private let mouthWidth: CGFloat = 0.137
    private let mouthLipPad: CGFloat = 0.1

    var body: some View {
        ZStack(alignment: .topLeading) {
            Artwork.image("bed").resizable().frame(width: bedSize.width, height: bedSize.height).offset(y: bedDrop)
            if state.isResting {
                Artwork.image("cat-lying").resizable()
                    .frame(width: lyingSize.width, height: lyingSize.height)
                    .offset(x: (bedSize.width - lyingSize.width) / 2, y: 17)
                    .transition(.opacity)
            } else {
                sittingCat.offset(x: sittingCatLeft).transition(.opacity)
            }
        }
        .frame(width: bedSize.width, height: bedSize.height + bedDrop, alignment: .topLeading)
        // An overlay, so the bubble can spill out to the right without moving the cat off centre.
        .overlay(alignment: .topLeading) { speech }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.3), value: state.isResting)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: state.bubbleText == nil)
    }

    @ViewBuilder private var speech: some View {
        if let text = state.bubbleText {
            let mouthY = mouthTopY * sittingSize.height
            let cheek = sittingCatLeft + sittingSize.width * 0.9 // the right edge of the cat's head
            ZStack(alignment: .topLeading) {
                // Two little clouds leading from beside the cat's face to the bubble, like the ones floating by the bed.
                tailPuff(9).offset(x: cheek + 6, y: mouthY + 4)
                tailPuff(14).offset(x: cheek + 17, y: mouthY - 7)
                SpeechCloud(text: text).offset(x: cheek + 30, y: mouthY - 28)
            }
            .frame(width: 520, alignment: .topLeading)
            .transition(.scale(scale: 0.5, anchor: UnitPoint(x: 0.2, y: 0.3)).combined(with: .opacity))
        }
    }

    private func tailPuff(_ size: CGFloat) -> some View {
        Circle()
            .fill(LinearGradient(colors: [Palette.cloudTop, Palette.cloud], startPoint: .top, endPoint: .bottom))
            .overlay(Circle().stroke(Palette.outline, lineWidth: 2.5))
            .frame(width: size, height: size)
    }

    private var sittingCat: some View {
        Artwork.image("cat-sitting").resizable()
            .frame(width: sittingSize.width, height: sittingSize.height)
            .overlay(alignment: .topLeading) {
                let size = mouthWidth * sittingSize.width
                Artwork.mouth(state.mouthShape).resizable()
                    .frame(width: size, height: size)
                    .offset(x: mouthCentreX * sittingSize.width - size / 2, y: mouthTopY * sittingSize.height - mouthLipPad * size)
            }
    }
}

/// The speech bubble: the model's words inside a cloud drawn like the artwork's.
private struct SpeechCloud: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .lineSpacing(2)
            .foregroundStyle(Palette.ink)
            .lineLimit(4)
            .truncationMode(.head) // a long turn shows its newest words
            .frame(maxWidth: 250, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 30)
            .padding(.vertical, 26)
            .background(CloudOutline())
            .shadow(color: Palette.outline.opacity(0.18), radius: 8, y: 4)
    }
}

/// A filled, outlined cloud, shaded like the cloud under the cat's bed.
private struct CloudOutline: View {
    var body: some View {
        PuffyCloud()
            .fill(LinearGradient(colors: [Palette.cloudTop, Palette.cloud], startPoint: .top, endPoint: .bottom))
            .overlay(PuffyCloud().stroke(Palette.outline, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round)))
    }
}

/// A cloud like the ones in the artwork: a rounded body ringed with puffs of uneven sizes, big along the top,
/// smaller along the bottom and a round one at each end, joined into one outline.
/// The puff sizes follow a fixed pattern, so the outline stays put as the text grows.
struct PuffyCloud: Shape {
    private static let puffPattern: [CGFloat] = [1.0, 0.72, 1.15, 0.82, 1.05, 0.78, 0.95]

    func path(in rect: CGRect) -> Path {
        let puff = min(rect.height * 0.36, 20) // a typical puff's radius
        let body = rect.insetBy(dx: puff * 0.7, dy: puff * 0.7)
        var cloud = CGPath(roundedRect: body, cornerWidth: min(body.height / 2, puff), cornerHeight: min(body.height / 2, puff), transform: nil)
        func addCircle(_ centre: CGPoint, _ radius: CGFloat) {
            cloud = cloud.union(CGPath(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2), transform: nil))
        }
        func addRow(y: CGFloat, size: CGFloat, startingAt patternIndex: Int) {
            var x = body.minX + puff * 0.6
            var index = patternIndex
            while x <= body.maxX - puff * 0.6 {
                let radius = puff * size * Self.puffPattern[index % Self.puffPattern.count]
                addCircle(CGPoint(x: x, y: y), radius)
                x += radius * 1.35
                index += 1
            }
        }
        addRow(y: body.minY + puff * 0.2, size: 1, startingAt: 0)
        addRow(y: body.maxY - puff * 0.3, size: 0.75, startingAt: 3)
        let endRadius = min(body.height * 0.55, puff * 1.3)
        addCircle(CGPoint(x: body.minX + endRadius * 0.4, y: body.midY), endRadius)
        addCircle(CGPoint(x: body.maxX - endRadius * 0.4, y: body.midY + puff * 0.1), endRadius * 0.92)
        return Path(cloud)
    }
}

/// Colours sampled from the bed artwork by prepare_assets.py.
enum Palette {
    static let cloudTop = Color(red: 253 / 255, green: 247 / 255, blue: 244 / 255)
    static let cloud = Color(red: 248 / 255, green: 230 / 255, blue: 224 / 255)
    static let outline = Color(red: 163 / 255, green: 96 / 255, blue: 89 / 255)
    static let ink = Color(red: 128 / 255, green: 70 / 255, blue: 64 / 255) // a shade darker than the outline, so text reads
}

/// The prepared artwork in the app's resources, each loaded once.
enum Artwork {
    @MainActor private static var loaded: [String: Image] = [:]

    @MainActor static func image(_ name: String) -> Image {
        if let image = loaded[name] { return image }
        guard let url = Bundle.module.url(forResource: name, withExtension: "png"), let picture = NSImage(contentsOf: url) else {
            fatalError("missing artwork \(name).png: run pounce/scripts/prepare_assets.py")
        }
        let image = Image(nsImage: picture)
        loaded[name] = image
        return image
    }

    @MainActor static func mouth(_ index: Int) -> Image {
        image(String(format: "mouth-%02d", index))
    }
}
