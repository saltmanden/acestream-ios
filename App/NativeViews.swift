import SwiftUI
import UIKit
import AVKit
import GoogleCast

struct NativeVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.showsPlaybackControls = true
        controller.videoGravity = .resizeAspect
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

struct AirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView(frame: .zero)
        view.tintColor = .white
        view.activeTintColor = UIColor(red: 0.26, green: 0.93, blue: 0.76, alpha: 1)
        view.prioritizesVideoDevices = true
        view.accessibilityLabel = "Choose AirPlay device"
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct CastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> GCKUICastButton {
        let button = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        button.tintColor = .white
        button.accessibilityLabel = "Choose Chromecast device"
        return button
    }

    func updateUIView(_ uiView: GCKUICastButton, context: Context) {}
}
