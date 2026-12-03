import AppKit
import WebKit

/// The site's web view. While a native page (Library, Catalog, Settings) covers it, it must stay
/// "visible" for WebKit (music, page drawing), but it should not react to the mouse: otherwise the
/// site's tooltips ("Home") and hand cursors show up over the native page. `passive` turns that off.
/// Clicks the app sends on purpose (`NowPlayingBridge.clickInPage`) call mouseDown/Up directly and
/// still work.
final class SiteWebView: WKWebView {
    var passive = false {
        didSet {
            guard passive != oldValue, passive else { return }
            removeAllToolTips()
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) { if !passive { super.mouseMoved(with: event) } }
    override func mouseEntered(with event: NSEvent) { if !passive { super.mouseEntered(with: event) } }
    override func mouseExited(with event: NSEvent) { if !passive { super.mouseExited(with: event) } }
    override func cursorUpdate(with event: NSEvent) { if !passive { super.cursorUpdate(with: event) } }
    override func addToolTip(_ rect: NSRect, owner: Any, userData data: UnsafeMutableRawPointer?) -> NSView.ToolTipTag {
        passive ? 0 : super.addToolTip(rect, owner: owner, userData: data)
    }
    override var toolTip: String? {
        get { passive ? nil : super.toolTip }
        set { super.toolTip = newValue }
    }
}
