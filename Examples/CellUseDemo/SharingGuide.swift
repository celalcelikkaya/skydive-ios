import SwiftUI
import ImageIO

struct SharingGuide: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss
    @State private var replay = UUID()
    let proceed: () -> Void
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if !reduced, let url = Bundle.main.url(forResource:"SharingGuide",withExtension:"gif") {
                    PickerMovie(url:url).id(replay)
                        .aspectRatio(360.0/404,contentMode:.fit)
                        .frame(maxWidth:360).accessibilityHidden(true)
                    Button("Replay guide",systemImage:"arrow.clockwise") { replay = UUID() }
                }
                VStack(alignment:.leading,spacing:10) {
                    Text("Tap Share Entire Screen once.").font(.headline)
                    Text("Wait for the countdown. If the panel stays open, tap outside it to return to SkyPhone.")
                    Text("Stop Sharing ends the session. Dismiss the panel and tap Start sharing in SkyPhone to try again.")
                }
                Text("Starting a session shares your microphone and entire screen, including visible notifications, with your chosen assistant.")
                    .font(.body).fixedSize(horizontal: false, vertical: true)
                Button("Continue to screen sharing") { proceed(); dismiss() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Button("Cancel") { dismiss() }
            }.padding()
        }
    }
}

private struct PickerMovie: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        view.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        if let source = CGImageSourceCreateWithURL(url as CFURL,nil) {
            // The GIF optimizer coalesces identical frames during the countdown.
            // UIImageView expects equal time per item, so reuse each decoded
            // image for the declared number of 100 ms ticks in this asset.
            var frames = [UIImage]()
            for index in 0..<CGImageSourceGetCount(source) {
                guard let cg = CGImageSourceCreateImageAtIndex(source,index,nil) else { continue }
                let properties = CGImageSourceCopyPropertiesAtIndex(source,index,nil) as? [CFString:Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString:Any]
                let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)
                let ticks = max(1,Int(((delay?.doubleValue ?? 0.1)*10).rounded()))
                frames.append(contentsOf:repeatElement(UIImage(cgImage:cg),count:ticks))
            }
            view.image = frames.last
            view.animationImages = frames
            view.animationDuration = Double(frames.count)/10
            view.animationRepeatCount = 1
            view.startAnimating()
        }
        return view
    }
    func updateUIView(_ view: UIImageView, context: Context) {}
}
