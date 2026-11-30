import SwiftUI

/// Design tokens (docs/design/README.md §3). Each is a Color Set in
/// Assets.xcassets with a light and a dark value; views use only these names.
enum Palette {
    static let background = Color("Background")
    static let ink = Color("Ink")
    /// Links in replies: the system's link blue, in both appearances.
    static let link = Color(uiColor: .link)
    static let onInk = Color("OnInk")
    static let secondary = Color("TextSecondary")
    /// A swipe action's button. The system draws its label white, and the ink is near white in
    /// dark mode, which hid 归档 and 取消归档: there it is the secondary grey, as 置顶 is.
    static let swipe = Color(uiColor: UIColor { traits in
        UIColor(named: traits.userInterfaceStyle == .dark ? "TextSecondary" : "Ink") ?? .label
    })
    static let faint = Color("TextFaint")
    /// Composer and command blocks.
    static let field = Color("Field")
    /// Grouped lists and the terminal.
    static let grouped = Color("Grouped")
    /// User bubbles, the search field, the selected row.
    static let bubble = Color("Bubble")
    /// Secondary buttons (reject, restart).
    static let control = Color("Control")
    static let stroke = Color("Stroke")
    static let running = Color("StatusRunning")
    static let waiting = Color("StatusWaiting")
    /// The one color of the drawn icons on 探索: the piece of each that says what it does.
    static let spot = Color("Spot")
    /// Blue for app controls and symbols on both light and dark surfaces.
    static let icon = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.67, green: 0.77, blue: 1, alpha: 1)
            : UIColor(red: 0.17, green: 0.32, blue: 0.69, alpha: 1)
    })
    static let addedBackground = Color("DiffAddBackground")
    static let added = Color("DiffAddText")
    static let removedBackground = Color("DiffDeleteBackground")
    static let removed = Color("DiffDeleteText")
    static let scrim = Color("Scrim")
}

private enum SkinTone {
    static let top = Color(red: 0xDF / 255, green: 0xE5 / 255, blue: 0xFD / 255)
    static let middle = Color(red: 0xE7 / 255, green: 0xEB / 255, blue: 0xFE / 255)
    static let bottom = Color(red: 0xF0 / 255, green: 0xF0 / 255, blue: 0xFA / 255)
}

struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark {
            Palette.background
        } else {
            LinearGradient(
                stops: [
                    .init(color: SkinTone.top, location: 0.00),
                    .init(color: SkinTone.middle, location: 0.45),
                    .init(color: SkinTone.bottom, location: 1.00),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

extension View {
    @ViewBuilder
    func skinNavigationBackground() -> some View {
        if #available(iOS 18.0, *) {
            containerBackground(for: .navigation) { AppBackground() }
        } else {
            background { AppBackground().ignoresSafeArea(.container) }
        }
    }

    /// One canvas through the scroll view, status bar and space behind the native tab bar.
    func featurePage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AppBackground().ignoresSafeArea(.container) }
            .skinNavigationBackground()
            .toolbarBackground(.hidden, for: .navigationBar)
    }

    func featurePanel(cornerRadius: CGFloat = 18) -> some View {
        background { FeaturePanel(cornerRadius: cornerRadius) }
    }
}

/// A stable fill keeps text legible when there is little content behind the panel. No outline: an
/// edge around every panel is the boxed look the app moved away from.
private struct FeaturePanel: View {
    @Environment(\.botSettingsAccent) private var accent
    var cornerRadius: CGFloat = 18
    var fill = Palette.grouped

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(fill)
            .overlay {
                if let accent { shape.fill(accent.opacity(0.12)) }
            }
            .allowsHitTesting(false)
    }
}

/// The window reads the saved choice even before the engine can answer. A local change takes
/// effect immediately and is mirrored to `ui-theme.preference` when the engine supports it.
enum ThemePreference {
    static let key = "dsh.theme.preference"
    static let pendingKey = "dsh.theme.pendingPreference"
    static let system = "system"

    static func isValid(_ preference: String) -> Bool {
        [system, "light", "dark"].contains(preference)
    }

    static func style(_ preference: String) -> UIUserInterfaceStyle {
        switch preference {
        case "light": .light
        case "dark": .dark
        default: .unspecified
        }
    }
}

/// Sets the appearance on the window itself. `preferredColorScheme(nil)` does not bring a
/// sheet that is already up back to the system's: going from 深色 to 跟随系统 left 设置 dark.
struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> Probe { Probe(style: style) }

    func updateUIView(_ view: Probe, context: Context) {
        view.style = style
        view.window?.overrideUserInterfaceStyle = style
    }

    final class Probe: UIView {
        var style: UIUserInterfaceStyle

        init(style: UIUserInterfaceStyle) {
            self.style = style
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used from a nib") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}

/// A card on a blank conversation's home: an icon, a name, and one line saying what it does.
struct HomeCardLabel: View {
    let title: Text
    let detail: LocalizedStringKey
    let icon: String
    let tint: Color
    /// True for the two cards that open a menu (the workspace and the preset); the rest navigate.
    var chevron = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                title
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.faint)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

/// One choice in a row of them. The picked pill is a tint of the page's blue: an ink-filled capsule
/// read as a black block on the pale page, which is what the outlined look was being blamed for.
struct SelectablePill: View {
    let title: Text
    let selected: Bool

    var body: some View {
        title
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? Palette.ink : Palette.secondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(selected ? Palette.bubble : Palette.control, in: Capsule())
            .overlay { if selected { Capsule().strokeBorder(Palette.link.opacity(0.25)) } }
            .contentShape(Capsule())
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Pill buttons: `.primary` is ink on the page, `.secondary` the grey control fill.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, outline }
    var kind: Kind = .primary
    var height: CGFloat = 52
    var fill = true
    @Environment(\.isEnabled) private var isEnabled

    init(kind: Kind, height: CGFloat, fill: Bool) {
        self.kind = kind
        self.height = height
        self.fill = fill
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(height >= 44 ? .callout.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? (kind == .primary ? Palette.onInk : Palette.ink) : Palette.secondary)
            .padding(.horizontal, 16)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: height)
            .background {
                if isEnabled {
                    switch kind {
                    case .primary: Capsule().fill(Palette.ink)
                    case .secondary: Capsule().fill(Palette.control)
                    case .outline: Capsule().strokeBorder(Palette.stroke)
                    }
                } else {
                    Capsule().fill(Palette.control)
                        .overlay { Capsule().strokeBorder(Palette.stroke) }
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static func capsule(_ kind: CapsuleButtonStyle.Kind = .primary, height: CGFloat = 52, fill: Bool = true) -> CapsuleButtonStyle {
        CapsuleButtonStyle(kind: kind, height: height, fill: fill)
    }
}

extension EnvironmentValues {
    /// Settings context for views that still differentiate their system presentation.
    @Entry var systemLists = false
    @Entry var botSettingsAccent: Color? = nil
    @Entry var botSettingsContrast = false
}

/// Every switch in the app: the system's, in its green. Left to the page's ink tint, the track is
/// black, and in the dark white under the white knob: one white block, on or off hard to tell.
/// Set on the window, so a plain `Toggle` gets it; but under an explicit `.tint(…)` the window's
/// style no longer reaches the switch, so the ink is always set with `inkTint()`, which sets this
/// style again with it. A new switch, not `Toggle(configuration)`: that one keeps the page's tint.
/// In a menu the toggle stays a checkmark.
struct AppSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.switch)
            .tint(Palette.link)
    }
}

extension ToggleStyle where Self == AppSwitchStyle {
    static var appSwitch: AppSwitchStyle { AppSwitchStyle() }
}

extension View {
    /// App actions share the adaptive blue. Switches keep their own on/off appearance.
    func inkTint() -> some View { tint(Palette.icon).toggleStyle(.appSwitch) }
}

/// The switch alone, for rows that lay out their own label (plugins).
struct AppSwitch: View {
    @Binding var isOn: Bool
    var label: Text?

    var body: some View {
        Toggle(isOn: $isOn) { label ?? Text("") }
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Palette.link)
    }
}

/// Running / waiting indicator: the only colour besides diffs.
struct StatusDot: View {
    enum State { case running, waiting }
    let state: State
    var size: CGFloat = 7
    var halo = false

    var body: some View {
        let color = state == .running ? Palette.running : Palette.waiting
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .background { if halo { Circle().fill(color.opacity(0.15)).frame(width: size + 8, height: size + 8) } }
            .accessibilityLabel(state == .running ? Text("运行中") : Text("等待允许"))
    }
}

/// Keep the list native while drawing its own background through the safe areas.
struct GroupedListStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .contentMargins(.bottom, 16, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .featurePage()
    }
}

enum BotSettingsColor {
    static let ink = adaptive(0x172036, 0xF1F4FF)
    static let detail = adaptive(0x39445C, 0xC3CDE3)
    static let surface = adaptive(0xF5F7FF, 0x222B40)
    static let selected = adaptive(0xE1EAFF, 0x2A3A58)
    static let edge = adaptive(0x56637C, 0xB0BCD3)
    static let focus = adaptive(0x244EAD, 0xACC5FF)
    static let error = adaptive(0x8A252E, 0xFFC2C7)
    static let switchMark = adaptive(0xFFFFFF, 0x172036)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

struct BotSettingsSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label.foregroundStyle(BotSettingsColor.ink)
                Spacer(minLength: 4)
                Capsule()
                    .fill(configuration.isOn ? BotSettingsColor.focus : BotSettingsColor.surface)
                    .overlay { Capsule().strokeBorder(BotSettingsColor.edge, lineWidth: 1) }
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(configuration.isOn ? BotSettingsColor.switchMark : BotSettingsColor.edge)
                            .padding(.horizontal, 4)
                    }
                    .frame(width: 48, height: 28)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
            .botSettingsControl()
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

struct BotSettingsChoiceMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(BotSettingsColor.ink)
            .frame(width: 17, height: 17)
            .background(BotSettingsColor.surface, in: Circle())
            .overlay { Circle().strokeBorder(BotSettingsColor.edge, lineWidth: 1) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct BotSettingsControl: ViewModifier {
    @Environment(\.botSettingsContrast) private var contrast
    @Environment(\.isFocused) private var focused
    var selected: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if contrast {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            content
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background { if selected { shape.fill(BotSettingsColor.selected) } }
                .overlay {
                    if focused || selected {
                        shape.strokeBorder(focused ? BotSettingsColor.focus : BotSettingsColor.edge,
                                           lineWidth: focused ? 2 : 1)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func botSettingsControl(selected: Bool = false) -> some View {
        modifier(BotSettingsControl(selected: selected))
    }
}

private struct GroupedRowStyle: ViewModifier {
    @Environment(\.botSettingsContrast) private var botContrast
    var highlighted: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if botContrast {
            content
                .listRowBackground(highlighted ? BotSettingsColor.selected : BotSettingsColor.surface)
                .listRowSeparatorTint(BotSettingsColor.edge.opacity(0.22))
        } else {
            content
                .listRowBackground(
                    FeaturePanel(cornerRadius: 14, fill: highlighted ? Palette.control : Palette.grouped)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .accessibilityHidden(true)
                )
                .listRowSeparator(.hidden)
        }
    }
}

extension View {
    func groupedList() -> some View { modifier(GroupedListStyle()) }

    /// Apply settings context and the app’s ink tint to a stack or sheet.
    func settingsStyle() -> some View {
        environment(\.systemLists, true).inkTint()
    }

    /// A picker's value in the grey of the other rows' values; the page's ink tint would paint it black.
    /// Only the value: the row's icon keeps the ink.
    func pickerValueTint() -> some View { tint(Palette.secondary) }

    /// The background of a page that puts something of its own (tabs, an empty state) around a `groupedList()`.
    func pageBackground() -> some View { featurePage() }

    /// A tab's own list, between the title bar and the tab bar: from iOS 26 both bars are
    /// see-through and what scrolls under them softens, as on the system's pages. Left to the
    /// system the bottom edge stayed sharp, and the top was a frosted band ending in a line.
    @ViewBuilder
    func tabEdgesSoftened() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        } else {
            self
        }
    }

    /// Let the system fade the transcript underneath the glass navigation controls.
    @ViewBuilder
    func conversationBar() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        } else {
            toolbarBackground(Palette.background, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }

    @ViewBuilder
    func barTitleGlass() -> some View {
        if #available(iOS 26.0, *) {
            padding(.horizontal, 6).glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self
        }
    }

    /// A conversation's composer at the bottom. From iOS 26 it floats as the top bar does:
    /// the messages run on under it and soften at the edge. Before, on the page colour.
    /// The dock tells its window where it starts (`BottomDocks`), for the notices above it.
    @ViewBuilder
    func conversationDock(@ViewBuilder _ dock: () -> some View) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { dock().modifier(DockReport()) }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { dock().modifier(DockReport()).background(Palette.background) }
        }
    }

    /// A floating control's surface: the system's glass from iOS 26, the outlined page colour before.
    @ViewBuilder
    func floatingGlass(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(Palette.background, in: shape)
                .overlay(shape.stroke(Palette.stroke))
                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        }
    }

    /// The composer's own surface. From iOS 26 the system's glass, so the messages it floats
    /// over show through it as they do through the bars. Before, the field's fill.
    @ViewBuilder
    func composerSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(Palette.field, in: shape)
        }
    }

    /// A text field in a bar answers only on its lines; the bar's room above and below them,
    /// `beyond` past the field's own frame, puts the caret in it too. With one line that room is
    /// most of the bar, and a tap there went nowhere: it took a second tap. A UIKit tap, as a
    /// SwiftUI one this close to the bottom of the screen arrives late on a device.
    func focusesOnTap(_ focus: FocusState<Bool>.Binding, beyond: CGFloat = 0) -> some View {
        background {
            FocusTap { focus.wrappedValue = true }
                .padding(.vertical, -beyond)
                .accessibilityHidden(true)
        }
    }

    /// A small control keeps its look; the tappable area grows to the 44 pt a thumb needs.
    func hitTarget(_ size: CGFloat = 44) -> some View {
        frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
            // A pointer (iPad): the area lights up as it passes.
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 12, style: .continuous))
            .hoverEffect(.highlight)
    }

    /// The reading column of a wide window, centred. A phone is narrower: nothing changes there.
    func readableWidth() -> some View {
        frame(maxWidth: readableColumnWidth, alignment: .leading).frame(maxWidth: .infinity)
    }

    /// One saving model for edit pages: 取消 and 保存 in the toolbar, where the keyboard never covers them.
    func saveToolbar(canSave: Bool, saving: Bool = false, cancel: (() -> Void)? = nil, save: @escaping () -> Void) -> some View {
        toolbar {
            if let cancel { ToolbarItem(placement: .cancellationAction) { Button("取消", action: cancel) } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("保存", action: save).disabled(!canSave) }
            }
        }
    }

    /// Row fill (and no separators: rows group by space) for lists styled with
    /// `groupedList()`; applies to every row of a `Section`.
    func groupedRow(highlighted: Bool = false) -> some View {
        modifier(GroupedRowStyle(highlighted: highlighted))
    }

    /// A close button for a view presented as a sheet (it may also be pushed, where it has none).
    func closeButton(_ dismiss: DismissAction) -> some View {
        closeButton { dismiss() }
    }

    /// The same button, for a view its presenter closes.
    func closeButton(action: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: action) { Image(systemName: "xmark") }
                    .accessibilityLabel("关闭")
            }
        }
    }

    /// Leaves the page once `done` turns true: pops it, or closes the sheet it is the root of.
    /// For pushed pages that push further, which must not read `dismiss` themselves: on iOS 17
    /// that value moves with the navigation stack, so the page's body and the stack kept
    /// updating each other until the app was killed. Here nothing reads it before it is used.
    func dismisses(when done: Bool) -> some View {
        background { if done { Dismissal() } }
    }
}

private struct Dismissal: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear.onAppear { dismiss() }
    }
}

extension GeometryProxy {
    /// iPhone Duo's fold while the device is partly open: the strip it takes out of this view,
    /// in the view's own coordinates. Nil when the device is flat or closed, when the fold
    /// misses this view, and on everything that does not fold.
    var fold: CGRect? {
        // Reserved regions came with the iOS 27.1 SDK (SwiftUI 8.1): Xcode 26 still builds the app.
        #if canImport(SwiftUI, _version: 8.1)
        guard #available(iOS 27.1, *) else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        return reservedRegions(kind: .division).map(\.frame).first { $0.intersects(bounds) }
        #else
        return nil
        #endif
    }
}

/// Lines past this are hard to follow, and a window can be far wider.
let readableColumnWidth: CGFloat = 760

/// Haptics, one vocabulary for the whole app (they follow the system's vibration setting):
/// a light tap for sending and small actions, a firmer one for stopping, a selection tick
/// for switches and pickers, and notifications for approvals, success and errors.
@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func firm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    /// Keys and repeated small presses.
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

/// Copy with a success tick.
@MainActor
func copyToPasteboard(_ text: String) {
    UIPasteboard.general.string = text
    Haptics.success()
}

/// The system share sheet, presented from whatever is on top. Not `ShareLink`:
/// in a sheet opened from the chat, a `ShareLink` (in a toolbar menu at least)
/// presents from the root controller, which is already presenting that sheet,
/// so UIKit refuses and the tap does nothing.
@MainActor
func presentShareSheet(_ items: [Any]) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard var top = scene?.keyWindow?.rootViewController else { return }
    while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
    let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
    // iPad shows it as a popover, which needs an anchor: the middle of the page, no arrow.
    if let popover = controller.popoverPresentationController {
        popover.sourceView = top.view
        popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        popover.permittedArrowDirections = []
    }
    top.present(controller, animated: true)
}

/// Hide the keyboard, whichever field (or the terminal) holds it. Not by sending
/// `resignFirstResponder` up the responder chain: the terminal answers
/// `canPerformAction` for its own menu only, so that action passes it by.
@MainActor
func dismissKeyboard() {
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.windows.forEach { $0.endEditing(true) }
    }
}

/// Empty the focused text view in place. Clearing a SwiftUI binding while a Chinese
/// input method is composing leaves the old text on screen (the binding is empty, the
/// view is not); ending the composition and emptying the view directly keeps the two
/// in step without rebuilding the field, so focus and the keyboard stay.
@MainActor
func clearFocusedTextInput() {
    switch UIResponder.focused {
    case let view as UITextView:
        view.unmarkText()
        view.text = ""
    case let field as UITextField:
        field.unmarkText()
        field.text = ""
    default:
        break
    }
}

/// The same for the system's search field, when code ends its search (a match was picked).
/// Left alone, the field commits what a Chinese input method was composing as it closes and
/// writes it back to the binding just emptied: the list stays on the matches, with the field
/// out of sight. Only a search field: beside a conversation the keyboard may be the composer's.
@MainActor
func clearFocusedSearchField() {
    guard let field = UIResponder.focused as? UISearchTextField else { return }
    field.unmarkText()
    field.text = ""
}

extension UIResponder {
    /// The text view holding the keyboard, if one does (a multi-line SwiftUI field is one).
    @MainActor static var focusedTextView: UITextView? { focused as? UITextView }
}

private extension UIResponder {
    static weak var found: UIResponder?

    /// The first responder: an action sent to nil reaches it.
    static var focused: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(captureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    @objc func captureFirstResponder() { UIResponder.found = self }
}

/// The drawer button: two lines, the lower one shorter.
struct DrawerGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let unit = rect.width / 24
        path.move(to: CGPoint(x: 4 * unit, y: rect.minY + 8 * unit))
        path.addLine(to: CGPoint(x: 20 * unit, y: rect.minY + 8 * unit))
        path.move(to: CGPoint(x: 4 * unit, y: rect.minY + 16 * unit))
        path.addLine(to: CGPoint(x: 14 * unit, y: rect.minY + 16 * unit))
        return path
    }
}

struct DrawerButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DrawerGlyph()
                .stroke(Palette.icon, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .frame(width: 22, height: 22)
        }
        .accessibilityLabel("打开侧边栏")
    }
}

/// The tap behind a bar's text field (`focusesOnTap`).
private struct FocusTap: UIViewRepresentable {
    let tapped: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.tapped = tapped }

    func makeCoordinator() -> Coordinator { Coordinator(tapped: tapped) }

    @MainActor
    final class Coordinator: NSObject {
        var tapped: () -> Void
        init(tapped: @escaping () -> Void) { self.tapped = tapped }
        @objc func tap() { tapped() }
    }
}

/// A dock reporting its place to its window's `BottomDocks`, while it is on screen.
struct DockReport: ViewModifier {
    /// The fallback edge of a tab's pages rather than a dock of its own.
    var edge = false
    @Environment(BottomDocks.self) private var docks: BottomDocks?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { docks?.move(id, to: $0) }
            .onAppear { docks?.show(id, edge: edge) }
            .onDisappear { docks?.hide(id) }
    }
}

extension View {
    /// The bottom of this page's room, over the tab bar where there is one, as the fallback place
    /// for the notices (`BottomDocks`): on a page without a composer they sit above the bar.
    func tabBarEdgeForNotices() -> some View {
        overlay(alignment: .bottom) {
            Color.clear.frame(height: 0).modifier(DockReport(edge: true)).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
