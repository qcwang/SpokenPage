import SwiftUI

struct AudioStrip: View {
    @ObservedObject var store: AppStore
    let duration: Double

    let compact: Bool
    var showWaveform = true

    var body: some View {
        VStack(spacing: compact ? 5 : 11) {
            GeometryReader { geo in
                let fraction = min(1, max(0, store.position / max(duration, 0.001)))
                WaveTrack(samples: store.waveform, fraction: fraction)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let percent = min(1, max(0, value.location.x / max(geo.size.width, 1)))
                        store.seek(duration * percent)
                    })
                    .accessibilityElement()
                    .accessibilityLabel("播放进度")
                    .accessibilityValue(Ink.clock(store.position) + "，共 " + Ink.clock(duration))
                    .accessibilityAdjustableAction { direction in
                        store.seek(min(duration, max(0, store.position + (direction == .increment ? 5 : -5))))
                    }
            }.frame(height: showWaveform ? (compact ? 55 : 98) : 0)
                .clipped().allowsHitTesting(showWaveform).accessibilityHidden(!showWaveform)
            ZStack {
                HStack(spacing: 7) {
                    Text(Ink.clock(store.position))
                    Text("/").foregroundStyle(Ink.secondary)
                    Text(Ink.clock(duration)).foregroundStyle(Ink.secondary)
                    Spacer()
                    speedMenu
                }
                .font(.system(size: compact ? 15 : 17)).monospacedDigit()
                HStack(spacing: compact ? 24 : 36) {
                    ToolGlyph(icon: "gobackward.10", label: "后退 10 秒", size: compact ? 23 : 28) {
                        store.seek(store.position - 10)
                    }
                    Button(action: store.togglePlay) {
                        Image(systemName: store.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: compact ? 16 : 19))
                            .offset(x: store.playing ? 0 : 1)
                            .foregroundStyle(.white)
                            .frame(width: compact ? 40 : 50, height: compact ? 40 : 50)
                            .background(Ink.button, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.playing ? "暂停播放" : "播放原音")
                    .help(store.playing ? "暂停播放" : "播放原音")
                    ToolGlyph(icon: "goforward.10", label: "前进 10 秒", size: compact ? 23 : 28) {
                        store.seek(store.position + 10)
                    }
                }
                .disabled(duration <= 0)
            }
        }
        .padding(.bottom, compact ? 10 : 19)
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { speed in
                Button {
                    store.setSpeed(speed)
                } label: {
                    if store.speed == speed {
                        Label("\(speedLabel(speed))×", systemImage: "checkmark")
                    } else {
                        Text("\(speedLabel(speed))×")
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(speedLabel(store.speed) + "×")
                Image(systemName: "chevron.down").font(.system(size: 10))
            }.font(.system(size: 14))
                .frame(width: 86, height: 34)
                .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Ink.hairline))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("播放速度").accessibilityLabel("播放速度")
    }

    private func speedLabel(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(1...2)))
    }
}

private struct WaveTrack: View {
    let samples: [Double]
    let fraction: Double

    var body: some View {
        Canvas { canvas, size in
            let x = size.width * fraction
            let playhead = min(max(4, x), max(4, size.width - 4))
            let dim = Ink.teal.opacity(0.28)
            if samples.isEmpty {
                let baseline = CGRect(x: 0, y: size.height / 2 - 1, width: size.width, height: 2)
                canvas.fill(Path(baseline), with: .color(dim))
                canvas.fill(Path(CGRect(x: 0, y: baseline.minY, width: x, height: 2)), with: .color(Ink.teal))
            } else {
                let count = min(samples.count, max(1, Int(size.width / 4.5)))
                let spacing = size.width / CGFloat(count)
                for i in 0..<count {
                    let range = (i * samples.count / count)..<((i + 1) * samples.count / count)
                    let value = samples[range].max() ?? 0
                    let barHeight = max(4, value * (size.height - 14))
                    let center = spacing * (CGFloat(i) + 0.5)
                    let rect = CGRect(x: center - 1.6, y: (size.height - barHeight) / 2, width: 3.2, height: barHeight)
                    canvas.fill(Path(roundedRect: rect, cornerRadius: 1.6), with: .color(center <= x ? Ink.teal : dim))
                }
            }
            canvas.fill(Path(roundedRect: CGRect(x: playhead - 1.25, y: 8, width: 2.5, height: size.height - 11), cornerRadius: 1.25), with: .color(Ink.teal))
            canvas.fill(Path(ellipseIn: CGRect(x: playhead - 4.5, y: 4, width: 9, height: 9)), with: .color(Ink.teal))
        }
    }
}

struct RecordingPane: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(spacing: 26) {
            HStack(spacing: 9) {
                Circle().fill(store.paused ? Color.orange : .red).frame(width: 10, height: 10)
                Text(store.paused ? "录音已暂停" : "正在录音")
            }.font(.system(size: 18, weight: .medium))
            Text(Ink.clock(store.elapsed)).monospacedDigit()
                .font(.system(size: 65, weight: .light)).accessibilityLabel("录音时长 " + Ink.clock(store.elapsed))
            HStack(spacing: 4) {
                ForEach(0..<48, id: \.self) { index in
                    Capsule()
                        .fill(!store.paused && Double(index) / 48 < store.level ? Ink.teal : Ink.selected)
                        .frame(width: 4, height: 21)
                }
            }.accessibilityElement().accessibilityLabel("输入电平")
                .accessibilityValue("\(Int(100 * store.level))%")
            HStack(spacing: 13) {
                Button(action: store.togglePause) {
                    Label(store.paused ? "继续" : "暂停", systemImage: store.paused ? "mic.fill" : "pause.fill")
                }.buttonStyle(PaperButton(height: 43, horizontal: 20))
                Button(action: store.finishRecording) {
                    Label("结束并转写", systemImage: "stop.fill")
                }.buttonStyle(PaperButton(prominent: true, height: 43, horizontal: 20))
            }.padding(.top, 14)
            Text("结束后会先保存录音，再在本机转写。").foregroundStyle(Ink.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        .padding(.top, 10)
    }
}
