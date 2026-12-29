import Foundation
import SwiftUI

@main
struct SproutApp: App {
    var body: some Scene {
        WindowGroup {
            GardenView()
        }
    }
}

private struct GardenView: View {
    @State private var plant = SproutProgress()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let testing = ProcessInfo.processInfo.arguments.contains("-UITesting")

    private var message: (title: String, detail: String) {
        switch plant.count {
        case 0: return ("等一场小雨", "浇三次水，陪小芽开出第一朵花。")
        case 1: return ("小芽长高了", "一对新叶正朝着太阳伸懒腰。")
        case 2: return ("冒出花苞了", "再浇一次水，就能看见花开。")
        default: return ("开花啦！", "谢谢你，送给我三场小雨。")
        }
    }

    var body: some View {
        GeometryReader { view in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 12)
                    GardenScene(stage: plant.count)
                        .frame(height: min(400, view.size.height * 0.49))
                        .accessibilityHidden(true)
                    Spacer(minLength: 18)
                    Text(message.title)
                        .font(.largeTitle.bold())
                        .accessibilityIdentifier("stage-title")
                    Text(message.detail)
                        .font(.body)
                        .foregroundStyle(Color(rgb: 0x526A60))
                        .padding(.top, 9)
                    meter.padding(.top, 22)
                    Spacer(minLength: 28)
                    action.padding(.bottom, 16)
                }
                .frame(maxWidth: 440, minHeight: view.size.height)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color(rgb: 0x183F34))
        .background(Color(rgb: 0xFCFAF0).ignoresSafeArea())
        .preferredColorScheme(.light)
        .transaction { transaction in
            if testing || reduceMotion { transaction.disablesAnimations = true }
        }
    }

    private var header: some View {
        HStack {
            Label("小芽", systemImage: "leaf.fill")
                .font(.title2.bold())
            Spacer()
            if plant.flowers > 0 {
                Text(verbatim: "已开花 \(plant.flowers) 朵")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(rgb: 0x87422E))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(rgb: 0xFBE4D3), in: Capsule())
                    .accessibilityIdentifier("flowers")
                Spacer()
            }
            Button {
                plant.undo()
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("undo")
            .buttonStyle(.plain)
            .disabled(plant.count == 0)
            .opacity(plant.count == 0 ? 0.4 : 1)
        }
        .padding(.top, 8)
    }

    private var meter: some View {
        HStack(spacing: 7) {
            ForEach(0..<SproutProgress.goal, id: \.self) { index in
                Capsule()
                    .fill(Color(rgb: index < plant.count ? 0x28816C : 0xDCE6DA))
                    .frame(width: 26, height: 7)
            }
            Text(verbatim: "\(plant.count) / \(SproutProgress.goal)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .padding(.leading, 5)
                .accessibilityLabel(Text(verbatim: "已浇水 \(plant.count) 次"))
                .accessibilityIdentifier("water-count")
        }
    }

    private var action: some View {
        Button {
            if plant.isBlooming {
                plant.reset()
            } else {
                plant.water()
            }
        } label: {
            Label(plant.isBlooming ? "再种一株" : "浇水",
                  systemImage: plant.isBlooming ? "arrow.clockwise" : "drop.fill")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.vertical, 17)
                .frame(maxWidth: .infinity)
                .background(Color(rgb: 0x1D6350), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(plant.isBlooming ? "reset" : "water")
        .sensoryFeedback(.success, trigger: plant.isBlooming) { _, newValue in
            newValue && !testing && !reduceMotion
        }
    }
}

// Draw the garden in a fixed coordinate space so each device gets the same composition.
private struct GardenScene: View {
    let stage: Int

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 320
            context.translateBy(x: (size.width - 320 * scale) / 2,
                                y: (size.height - 320 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            var drawing = context

            func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rgb: UInt32) {
                let shape = Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
                drawing.fill(shape, with: .color(Color(rgb: rgb)))
            }

            func leaf(at y: CGFloat, side: CGFloat, length: CGFloat, color: UInt32) {
                let path = Path { p in
                    p.move(to: CGPoint(x: 160, y: y))
                    p.addQuadCurve(to: CGPoint(x: 160 + side * length, y: y - 35),
                                   control: CGPoint(x: 160 + side * 6, y: y - 44))
                    p.addQuadCurve(to: CGPoint(x: 160, y: y),
                                   control: CGPoint(x: 160 + side * (length - 5), y: y + 9))
                }
                drawing.fill(path, with: .color(Color(rgb: color)))
            }

            // Soft sky, sun, clouds and overlapping hills inside the round window.
            let sky = Path(ellipseIn: CGRect(x: 3, y: 3, width: 314, height: 314))
            drawing.clip(to: sky)
            drawing.fill(sky, with: .linearGradient(
                Gradient(colors: [Color(rgb: 0xBFE4DD), Color(rgb: 0xF7F3C9)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 265)))
            oval(207, 43, 56, 56, 0xFFD16C)
            oval(23, 91, 72, 16, 0xFFFCED)
            oval(41, 76, 32, 30, 0xFFFCED)
            oval(61, 84, 22, 21, 0xFFFCED)
            oval(246, 132, 60, 13, 0xFFFCED)
            oval(264, 120, 25, 24, 0xFFFCED)
            oval(-85, 184, 333, 184, 0xA6CF97)
            oval(60, 193, 356, 182, 0x78B590)
            oval(-68, 232, 478, 143, 0xCFE3A8)
            oval(85, 267, 150, 18, 0xA4C58B)

            // Each watering unlocks a taller stem, another leaf or a flower.
            let top = 163 - CGFloat(stage) * 25
            let stem = Path { p in
                p.move(to: CGPoint(x: 160, y: 213))
                p.addLine(to: CGPoint(x: 160, y: top))
            }
            drawing.stroke(stem, with: .color(Color(rgb: 0x2B7951)),
                           style: StrokeStyle(lineWidth: 7, lineCap: .round))
            leaf(at: 187, side: -1, length: 54, color: 0x479D56)
            leaf(at: 175, side: 1, length: 51, color: 0x226D4D)
            if stage >= 1 {
                leaf(at: 149, side: -1, length: 45, color: 0x6AB850)
                leaf(at: 138, side: 1, length: 39, color: 0x39965D)
            }
            if stage == 2 {
                oval(146, top - 25, 28, 33, 0xF38065)
                oval(149, top, 22, 10, 0x317954)
            } else if stage == 3 {
                for i in 0..<8 {
                    let angle = CGFloat(i) * .pi / 4
                    oval(144 + cos(angle) * 22, top - 16 + sin(angle) * 22,
                         32, 32, 0xF78066)
                }
                oval(142, top - 18, 36, 36, 0xFFD462)
            }

            // An earthenware pot with a little smile.
            let pot = Path { p in
                p.move(to: CGPoint(x: 104, y: 213))
                p.addLine(to: CGPoint(x: 216, y: 213))
                p.addLine(to: CGPoint(x: 204, y: 266))
                p.addQuadCurve(to: CGPoint(x: 194, y: 274), control: CGPoint(x: 203, y: 274))
                p.addLine(to: CGPoint(x: 126, y: 274))
                p.addQuadCurve(to: CGPoint(x: 116, y: 266), control: CGPoint(x: 117, y: 274))
                p.closeSubpath()
            }
            drawing.fill(pot, with: .color(Color(rgb: 0xE18A5E)))
            let rim = Path(roundedRect: CGRect(x: 95, y: 202, width: 130, height: 20),
                           cornerRadius: 8)
            drawing.fill(rim, with: .color(Color(rgb: 0xF4A475)))
            oval(136, 237, 7, 9, 0x563A2F)
            oval(177, 237, 7, 9, 0x563A2F)
            let smile = Path { p in
                p.move(to: CGPoint(x: 153, y: 246))
                p.addQuadCurve(to: CGPoint(x: 167, y: 246), control: CGPoint(x: 160, y: 256))
            }
            drawing.stroke(smile, with: .color(Color(rgb: 0x563A2F)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}
