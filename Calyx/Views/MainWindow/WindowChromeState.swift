import AppKit
import Observation

@MainActor
@Observable
final class WindowChromeState {

    var trafficLightsTrailingX: CGFloat?
    var isFullScreen = false

    var headerLayout: WindowHeaderLayout {
        WindowHeaderLayout(trafficLightsTrailingX: trafficLightsTrailingX, isFullScreen: isFullScreen)
    }
}
