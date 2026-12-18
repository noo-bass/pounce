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
    private let lyingSize = CGSize(width: 125, height: 114)
    // From prepare_assets.py: the mouth's centre on the sitting cat, and the mouth images' width, as shares of the cat.
    private let mouthCentre = CGPoint(x: 0.468, y: 0.428)
    private let mouthWidth: CGFloat = 0.198
    private let bedDrop: CGFloat = 34 // how far below the cat's top the bed starts, so the cat sits in it

    var body: some View {
        HStack(alignment: .top, spacing: -50) { // the bubble starts just right of the cat, over the bed's edge
            ZStack(alignment: .top) {
                Artwork.image("bed").resizable().frame(width: bedSize.width, height: bedSize.height).offset(y: bedDrop)
                if state.isResting {
                    Artwork.image("cat-lying").resizable().frame(width: lyingSize.width, height: lyingSize.height).offset(y: 16)
                } else {
                    sittingCat.offset(x: -5)
                }
            }
            .frame(width: bedSize.width, height: bedSize.height + bedDrop, alignment: .top)
            .animation(.easeInOut(duration: 0.25), value: state.isResting)

            if let text = state.bubbleText {
                HStack(alignment: .center, spacing: 4) {
                    puff(6)
                    puff(10)
                    CloudBubble(text: text)
                }
                .padding(.top, mouthCentre.y * sittingSize.height - 14) // level with the mouth
                .transition(.opacity)
            }
        }
        .frame(width: bedSize.width + 2 * 340, alignment: .leading) // room for the bubble on the right, while the cat stays centred
        .offset(x: 340)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.15), value: state.bubbleText == nil)
    }

    private var sittingCat: some View {
        Artwork.image("cat-sitting").resizable()
            .frame(width: sittingSize.width, height: sittingSize.height)
            .overlay(alignment: .topLeading) {
                let size = mouthWidth * sittingSize.width
                Artwork.mouth(state.mouthShape).resizable()
                    .frame(width: size, height: size)
                    .offset(x: mouthCentre.x * sittingSize.width - size / 2, y: mouthCentre.y * sittingSize.height - size / 2)
            }
    }

    /// The little clouds between the cat's mouth and the bubble.
    private func puff(_ size: CGFloat) -> some View {
        Circle().fill(Palette.cloud).overlay(Circle().stroke(Palette.outline, lineWidth: 2)).frame(width: size, height: size)
    }
}

private struct CloudBubble: View {
    let text: String
    private let longestShown = 200 // the end of a long turn, not a wall of text

    var body: some View {
        Text(text.count > longestShown ? "…" + text.suffix(longestShown) : text)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .foregroundStyle(Palette.outline)
            .frame(maxWidth: 280, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(CloudShape().fill(Palette.cloud))
            .overlay(CloudShape().stroke(Palette.outline, lineWidth: 3))
    }
}

/// A rectangle whose edges are a row of outward bumps, like the clouds the cat's bed sits on.
struct CloudShape: Shape {
    var bump: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let inner = rect.insetBy(dx: bump, dy: bump)
        let corners = [CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.minY),
                       CGPoint(x: inner.maxX, y: inner.maxY), CGPoint(x: inner.minX, y: inner.maxY)]
        var path = Path()
        path.move(to: corners[0])
        for index in 0..<4 {
            let start = corners[index], end = corners[(index + 1) % 4]
            let length = hypot(end.x - start.x, end.y - start.y)
            let bumpCount = max(1, Int((length / (bump * 3)).rounded()))
            // Clockwise on screen (y down), so outward is the edge direction turned a quarter to the left.
            let outward = CGPoint(x: (end.y - start.y) / length, y: -(end.x - start.x) / length)
            for step in 0..<bumpCount {
                let from = CGFloat(step) / CGFloat(bumpCount), to = CGFloat(step + 1) / CGFloat(bumpCount)
                let middle = (from + to) / 2
                path.addQuadCurve(
                    to: CGPoint(x: start.x + (end.x - start.x) * to, y: start.y + (end.y - start.y) * to),
                    control: CGPoint(x: start.x + (end.x - start.x) * middle + outward.x * bump * 2,
                                     y: start.y + (end.y - start.y) * middle + outward.y * bump * 2))
            }
        }
        path.closeSubpath()
        return path
    }
}

/// Colours sampled from the bed artwork by prepare_assets.py.
private enum Palette {
    static let cloud = Color(red: 248 / 255, green: 236 / 255, blue: 232 / 255)
    static let outline = Color(red: 163 / 255, green: 96 / 255, blue: 89 / 255)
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
