import SwiftUI

#if os(iOS)
import UIKit
#endif

// MARK: - 滚动方向

/// 底栏收起只关心方向，不关心具体偏移量：
///   - down：内容上移（手指上滑，列表向下滚动）→ 收起标签栏
///   - up：内容下移（手指下滑，列表向上滚动）→ 恢复标签栏
enum BottomChromeScrollDirection {
    case up
    case down
}

// MARK: - 可见性状态

/// 底栏收起状态。由 IOSMainWindow 以 @StateObject 持有，
/// 经 EnvironmentKey 下发给各 tab 页的滚动观察器。
/// 只做一件事：把滚动方向翻译成“收起 / 恢复”，值不变时不触发动画。
///
/// 注意：竖屏底栏默认是常驻的 Safari 风格小胶囊（`SafariStyleBottomBar`），
/// 不随滚动收起；关掉设置里的 Safari 风格开关后，竖屏恢复原版底栏
/// （`legacyBottomBar`），`isCollapsed` 由它读取，滚动收起恢复。
final class BottomChromeVisibility: ObservableObject {
    @Published private(set) var isCollapsed = false

    /// 方向变化时切换状态；重复的方向不做任何事，避免动画抖动。
    func apply(_ direction: BottomChromeScrollDirection) {
        let target = (direction == .down)
        guard target != isCollapsed else { return }
        withAnimation(AppAnimation.spring) {
            isCollapsed = target
        }
    }

    /// 切 tab 时调用：始终恢复底栏。
    func reset() {
        guard isCollapsed else { return }
        withAnimation(AppAnimation.spring) {
            isCollapsed = false
        }
    }
}

private struct BottomChromeVisibilityKey: EnvironmentKey {
    static let defaultValue: BottomChromeVisibility? = nil
}

extension EnvironmentValues {
    /// 未注入时为 nil（例如 iPad 布局），观察器回调为空操作，不会崩溃。
    var bottomChromeVisibility: BottomChromeVisibility? {
        get { self[BottomChromeVisibilityKey.self] }
        set { self[BottomChromeVisibilityKey.self] = newValue }
    }
}

#if os(iOS)

// MARK: - 滚动方向观察器

/// 挂在滚动视图内部，监听其 UIScrollView 的 contentOffset 变化，
/// 按累计位移判定滚动方向并回调。
///
/// 实现复用 PlaylistSearchScrollGesture 与 SceneScrollProbe 的套路：不加新的手势，
/// 只读已有 pan 手势过程中的 contentOffset，避免与滚动本身冲突，
/// 也避免 ScrollView 的手势竞争。要求 iOS 16+（与工程最低版本一致），
/// 无第三方依赖。
///
/// 注意：必须挂在 ScrollView 内容里的某个视图上（例如内容根 VStack），
/// 不能直接挂在 ScrollView 本身上——挂在 ScrollView 上时，背景视图是
/// ScrollView 的兄弟视图，沿 superview 向上找不到内层的 UIScrollView。
/// Coda 里滚动容器是 ScenePreservingScrollView（内含 ScrollView），挂法相同。
struct BottomChromeScrollObserver: UIViewRepresentable {
    /// 向下累计超过该距离后判定为“向下滚动”（收起）。
    var hideThreshold: CGFloat = 24
    /// 向上累计超过该距离后判定为“向上滚动”（恢复）。
    var showThreshold: CGFloat = 8
    var onDirection: (BottomChromeScrollDirection) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.hideThreshold = hideThreshold
        view.showThreshold = showThreshold
        view.onDirection = onDirection
    }

    static func dismantleUIView(_ view: ObserverView, coordinator: Void) {
        view.stopObserving()
    }

    final class ObserverView: UIView {
        var hideThreshold: CGFloat = 24
        var showThreshold: CGFloat = 8
        var onDirection: ((BottomChromeScrollDirection) -> Void)?

        private weak var scrollView: UIScrollView?
        private var lastOffsetY: CGFloat = 0
        private var downAccumulated: CGFloat = 0
        private var upAccumulated: CGFloat = 0
        private var lastReported: BottomChromeScrollDirection?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stopObserving()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            // 不在滚动视图内时静默不工作（例如 FM 页没有滚动视图），
            // 不触发 assertionFailure，避免误挂载导致崩溃。
            guard let scrollView = ancestor as? UIScrollView else { return }
            self.scrollView = scrollView
            lastOffsetY = scrollView.contentOffset.y
            scrollView.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
        }

        func stopObserving() {
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            scrollView = nil
            downAccumulated = 0
            upAccumulated = 0
        }

        @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            switch pan.state {
            case .began:
                lastOffsetY = scrollView.contentOffset.y
                downAccumulated = 0
                upAccumulated = 0
            case .changed:
                let offsetY = scrollView.contentOffset.y
                let delta = offsetY - lastOffsetY
                lastOffsetY = offsetY
                // 回到顶部时始终恢复底栏。
                if offsetY <= 0 {
                    downAccumulated = 0
                    upAccumulated = 0
                    report(.up)
                    return
                }
                if delta > 0 {
                    // 内容上移 = 向下滚动，累计到阈值后收起。
                    downAccumulated += delta
                    upAccumulated = 0
                    if downAccumulated >= hideThreshold {
                        downAccumulated = 0
                        report(.down)
                    }
                } else if delta < 0 {
                    // 内容下移 = 向上滚动，累计到阈值后恢复。
                    upAccumulated += -delta
                    downAccumulated = 0
                    if upAccumulated >= showThreshold {
                        upAccumulated = 0
                        report(.up)
                    }
                }
            case .ended, .cancelled, .failed:
                downAccumulated = 0
                upAccumulated = 0
            default:
                break
            }
        }

        /// 方向不变时不重复回调，避免无意义的动画。
        private func report(_ direction: BottomChromeScrollDirection) {
            guard direction != lastReported else { return }
            lastReported = direction
            onDirection?(direction)
        }
    }
}

#endif

// MARK: - 一行挂载修饰符

private struct BottomChromeScrollTrackingModifier: ViewModifier {
    @Environment(\.bottomChromeVisibility) private var visibility

    func body(content: Content) -> some View {
        #if os(iOS)
        content.background {
            BottomChromeScrollObserver { direction in
                visibility?.apply(direction)
            }
        }
        #else
        content
        #endif
    }
}

extension View {
    /// 在滚动视图内部挂载底栏收起观察器。
    /// 用法：在 ScenePreservingScrollView 内容的根视图上加 `.bottomChromeScrollTracking()`，
    /// 例如 `VStack { ... }.bottomChromeScrollTracking()`。
    /// macOS 下是空操作；未注入 bottomChromeVisibility 的环境（如 iPad）
    /// 下也是空操作。不要挂在 ScrollView 本身，也不要挂在没有滚动视图的页
    /// （如 FM 页）——后者静默不工作，不会崩溃。
    func bottomChromeScrollTracking() -> some View {
        modifier(BottomChromeScrollTrackingModifier())
    }
}
