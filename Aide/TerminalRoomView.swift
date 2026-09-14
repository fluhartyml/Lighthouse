//
//  TerminalRoomView.swift
//  Lighthouse
//
//  The terminal room. A window onto a Mac's tmux session, with a keyboard.
//
//  Michael, 2026-09-12: "instead of doing the dumb terminal on shell citadel, we can
//  add it in the lighthouse. so we can play around with it and not mess with shell
//  citadel till it works."
//
//  And on what it has to do, 2026-09-13: "i stll want to type like i can on this
//  terminal. i can type while your text is being echoed to the screen when i hit enter
//  it sends but looks like its in a cueue till you read it."
//
//  THAT SENTENCE IS THE DESIGN. The draft field is LOCAL and always live — typing into
//  it is never blocked by output arriving, because they are not the same thing. Text
//  goes to the Mac only on Return, and what happens to it after that is Claude's
//  business, not this view's. It looks queued because it IS queued, on the far side.
//
//  ⚠️ NO LOCAL ECHO. Typed text is not appended to the screen here — the far side
//  echoes it back itself, and doing both is how every character arrives twice. That
//  doubling is not hypothetical: the voice channel did exactly this on 2026-09-12 when
//  two readers watched one file, and it read as the app "saying everything twice".
//
//  ⚠️ THIS DRAWS A GRID, NOT A SCROLLING LOG. `TerminalEmulator` keeps rows × cols of
//  cells and this paints them. There is no scrollback here on purpose — tmux owns the
//  history, and a second copy on the phone would fight the redraw rather than extend it.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

struct TerminalRoomView: View {

    /// The left strip handed back to the system's swipe-back. Apple's edge recogniser
    /// claims roughly the first 20 points; this is wider on purpose, because a finger
    /// aiming for "near the left" is not precise and the cost of overlap is his session.
    private static let leftEdgeReservedForNavigation: CGFloat = 44

    /// iPhone landscape. `.compact` height is exactly that, and on macOS it is nil, which
    /// correctly leaves the Mac on the portrait-shaped layout.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscapePhone: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    @State private var terminal = DumbTerminal()
    @State private var store = ConnectionProfileStore()
    @State private var draft = ""
    @State private var showingConnections = false
    @State private var showingAppearance = false

    /// Font, kept per device rather than per connection — it is about his eyes, not
    /// about which machine he reached. His ask, 2026-09-13: "i also want to change the
    /// font and font sizes with a slider or number input like with SC."
    // ⛔ THE CONTROL GLYPHS ARE DOUBLE SIZE — HIS INSTRUCTION, 2026-09-14:
    // "can you make the glyphs 2 times as big?" — asked while looking at portrait, and
    // it is the answer to his opening complaint that morning: "the glyps on the portrait
    // are too small for fingrs."
    //
    // ⚠️ FINGERS, NOT EYES. These are not the terminal's text — that has its own ladder
    // (16/18/20/24) which he set himself and capped at 24 as "the largest you can offer",
    // so "twice as big" cannot mean the grid font. These are the things he TAPS: the
    // bolt, the keyboard, the (…) and the teletype. A tap target is sized by the thumb
    // that has to hit it, not by the room left over.
    //
    // Portrait was 19, landscape 24 — and the landscape strip had to widen with it, or a
    // 48pt glyph simply clips inside a 62pt column.
    /// The status block reads rather than gets tapped for its size, so it is smaller
    /// than the glyphs — "a smaller font", his words — and carries two lines at it.
    private static let stripStatus: CGFloat = 24
    private static let stripGlyph: CGFloat = 38          // was 19
    private static let stripGlyphLandscape: CGFloat = 48 // was 24
    private static let landscapeStripWidth: CGFloat = 96 // was 62

    @AppStorage("terminalFontSize") private var fontSize: Double = 11
    @AppStorage("terminalFontName") private var fontName: String = TerminalFont.systemMono.rawValue

    @FocusState private var draftFocused: Bool

    /// Remembered so a font change can re-measure without waiting for a layout pass.
    @State private var lastScreenSize: CGSize = .zero

    /// The measured cell box. The Canvas positions every glyph from this, so it must
    /// come from the same arithmetic that chose the column count — one source, or the
    /// drawing and the geometry disagree.
    @State private var cellSize: CGSize = .zero

    private var font: Font {
        (TerminalFont(rawValue: fontName) ?? .systemMono).font(size: fontSize)
    }

    var body: some View {
        // ⛔ THE STRIP TURNS SIDEWAYS IN LANDSCAPE. His instruction, 2026-09-13:
        // *"move the keyboard left enough to put the tool bar on the right"* and
        // *"the iphone duo puts the toolbar on the right of the screen."*
        //
        // The system keyboard cannot be narrowed or moved — it is always full width at the
        // bottom. What CAN move is everything else, and in landscape height is the scarce
        // dimension: the keyboard takes most of it, and a horizontal strip spends more of
        // what is left. Turned vertical on the right it costs WIDTH instead, which
        // landscape has to spare. He had just reported "there is zero terminal screen."
        // ⛔ SIZE CLASS, NOT GeometryReader — and that distinction is a bug he found.
        //
        // Detecting landscape with a top-level GeometryReader worked, and it silently
        // swallowed SwiftUI's KEYBOARD AVOIDANCE: a GeometryReader claims the whole space
        // and its children never receive the inset, so the compose field and Send sat
        // UNDERNEATH the keyboard. Michael, 2026-09-13: "tge text im typing and the send
        // areunder the keyboard."
        //
        // `verticalSizeClass == .compact` is iPhone landscape, costs no layout container,
        // and leaves the keyboard inset intact.
        Group {
            if isLandscapePhone {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        screenView
                        Divider()
                        composer
                    }
                    Divider()
                    verticalControlStrip
                }
            } else {
                VStack(spacing: 0) {
                    screenView
                    controlStrip
                    Divider()
                    composer
                }
            }
        }
        #if os(iOS)
        // The swipe-back and the scroll gesture share the left edge, and only one of them
        // destroys the session. Off while live; the back button is untouched.
        // ⛔ THE POP GATE IS OFF — the conflict was solved by GEOMETRY instead.
        //
        // His call, 2026-09-13: *"oh do the iphone duoway, use the right of the screen."*
        // On iPhone the left edge belongs to navigation. Taking the scroll gesture off
        // that strip means the swipe-back never has to be disabled, which is strictly
        // better than the earlier fix: that one removed a system gesture to protect his
        // session, and this one removes the overlap that made it dangerous.
        .background(InteractivePopGate(disabled: false))
        #endif
        .navigationTitle(terminal.ascii.sessionTitle ?? store.selected?.name ?? "Terminal")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // ⛔ NO NAVIGATION BAR. His ask, 2026-09-13: "the titlebar needs to go if possible."
        //
        // It costs about 44 points, which is two or three rows of terminal — and in
        // LANDSCAPE, with the keyboard pinned up, those rows are the difference between a
        // screen and nothing. He had just rotated and reported "there is zero terminal
        // screen."
        //
        // ⚠️ EVERYTHING THE BAR CARRIED MOVED TO THE CONTROL STRIP BELOW THE SCREEN,
        // INCLUDING THE WAY OUT. Hiding the bar removes the back button, and the
        // interactive swipe-back is deliberately disabled while connected — so without a
        // replacement he would be sealed in the room. That is why `dismiss` is wired to a
        // chevron there rather than left to the system.
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .toolbar {
            // Connect is its OWN button beside the status icon, not buried in the menu.
            // His note, 2026-09-13: "Connect should be near the lightning bolt or
            // something." It is the one control this room exists for and it was two taps
            // deep behind an icon that only reported state.
            ToolbarItem(placement: .primaryAction) {
                Button {
                    toggleConnection()
                } label: {
                    // ⚠️ TITLE AND ICON, NOT ICON ALONE. A toolbar Label renders icon-only
                    // by default, and this icon REPORTS STATE — a slashed bolt reads as
                    // "not connected", not as "tap me to connect". He described it back as
                    // "a picture of a lightning bolt with a 'no' slash", which is the icon
                    // doing its job and the button failing at its own.
                    Label(statusLabel, systemImage: statusSymbol)
                        .labelStyle(.titleAndIcon)
                }
                .disabled(terminal.state == .connecting)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    terminalMenu
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        // ⚠️ NO "Done" BUTTON ADDED AROUND THESE. Each sheet's own view carries one, and
        // wrapping it in a second put TWO side by side on his phone — caught on a
        // screenshot, 2026-09-13 10:35.
        .sheet(isPresented: $showingConnections) {
            NavigationStack { ConnectionsListView(store: store) }
        }
        // A new face or size changes the cell metrics, so the grid and the far side
        // both need the new column count — not just a repaint at the old one.
        // ⌨️ THE KEYBOARD STAYS UP, ON PURPOSE. His ask, 2026-09-13: "we need to have the
        // keyboard always showing so it doesnt hide". It is not only convenience — a
        // keyboard that comes and goes changes the view's height, which changes the row
        // count, which resizes the PTY and makes tmux repaint the whole screen. Every
        // dismissal was a full redraw and a different geometry. Pinning it makes the
        // grid stable.
        .onAppear {
            draftFocused = true
        }
        .onChange(of: terminal.state) { _, newState in
            draftFocused = true
            // ⛔ PUSH THE SIZE THE MOMENT THE CONNECTION GOES LIVE.
            //
            // resizePTY refuses to write unless the session is already live, and the
            // only caller was the layout pass — which runs BEFORE connecting. So the
            // measured size was computed, handed to a writer that did not exist yet, and
            // silently dropped. The PTY stayed at the 80x24 requested at connect time
            // while the grid was 33x16: tmux drew eighty columns and twenty-four rows
            // into a screen with thirty-three and sixteen, and everything past the end
            // piled onto the last row. That is the overlapping text, and it survived the
            // Canvas rewrite because it was never a drawing fault at all.
            if newState.isLive { pushSizeToFarSide() }
        }
        .onChange(of: fontName) { _, _ in remeasure() }
        .onChange(of: fontSize) { _, _ in remeasure() }
        .sheet(isPresented: $showingAppearance) {
            NavigationStack {
                TerminalAppearanceView(fontSize: $fontSize, fontName: $fontName,
                                       screenSize: lastScreenSize)
            }
            .presentationDetents([.medium])
        }
    }

    // MARK: - The screen

    private var screenView: some View {
        GeometryReader { geo in
            ZStack {
                Color(white: 0.06)

                if terminal.charsReceived == 0 {
                    Text(placeholder)
                        .font(font)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    // ⛔ TEXT, NOT A GRID — his specification, 2026-09-14.
                    //
                    // The grid mirrored tmux cell for cell, which is why the right-hand
                    // columns fell off: tmux draws 85 wide and the phone shows about 37.
                    // Holding TEXT instead means the phone wraps at its own width and
                    // nothing is cut. He made that argument himself: "no it doesnt if you
                    // answered me honestly about stripping everything from the tmux to
                    // the iphones local buffer."
                    //
                    // `grid` and TerminalEmulator are left in place, unrouted, the way
                    // TerminalView was — they are the record of how this worked.
                    // ⛔ THE PROMPT BOX SITS STILL AND THE OUTPUT SCROLLS PAST IT.
                    //
                    // His design, 2026-09-14: "when i typed on the terminal via macook the
                    // text showed up cleanly in the lines ... if the iphone repositioned
                    // them to the bottom the terminal text would scroll above them."
                    //
                    // That is how the Mac reads, and it is the shape the phone was missing:
                    // the box was floating in the middle of the flow, so what he had just
                    // typed moved every time output arrived.
                    //
                    // ⚠️ `pinned` IS EMPTY WHENEVER THE SPLIT IS NOT OBVIOUS, and then this
                    // is exactly the view it was before — one scrolling column.
                    let screen = terminal.ascii.screen(to: phoneColumns(for: geo.size))
                    VStack(spacing: 0) {
                        ScrollView {
                            // ⛔ WRAPPED HERE, NOT BY SwiftUI. The phone's own column count
                            // is the only place that knows how wide the screen actually is,
                            // and a hanging indent needs that number. His ask: "lets fix
                            // the wrapping."
                            Text(screen.scrolling)
                                .font(font)
                                .foregroundStyle(Color.green)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                                .id("bottom")
                        }
                        .defaultScrollAnchor(.bottom)

                        if !screen.pinned.isEmpty {
                            Text(screen.pinned)
                                .font(font)
                                .foregroundStyle(Color.green)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 6)
                                .padding(.bottom, 4)
                        }
                    }
                }
            }
            // Tell the far side how big the screen actually is. Without this tmux keeps
            // drawing for the 80x24 we asked for at connect time and the right-hand
            // columns fall off the phone.
            // ⚠️ DEFERRED OFF THE LAYOUT PASS. Resizing writes to @Observable state,
            // and doing that while SwiftUI is measuring is "Modifying state during view
            // update" — a purple warning at best and a crash at worst. A hop to the next
            // runloop turn costs one frame and removes the whole class of failure.
            .onChange(of: geo.size) { _, size in
                DispatchQueue.main.async { resize(for: size) }
            }
            .onAppear {
                let size = geo.size
                DispatchQueue.main.async { resize(for: size) }
            }
        }
    }

    /// The screen, drawn cell by cell at computed coordinates.
    ///
    /// ─────────────────────────────────────────────────────────────────────────────
    /// ⛔ THIS IS NOT LAID-OUT TEXT, AND THAT IS THE ENTIRE POINT.
    ///
    /// It was a `Text` per row, with same-styled cells merged into runs. Every plain
    /// ASCII row lined up perfectly and two kinds of row did not: the ones carrying the
    /// spinner (✽ ✳ ·) and the ones carrying box-drawing rules (─). Michael found it by
    /// looking rather than by reasoning: "the 'wrap collision' is in your 'thinking'
    /// animations ant the horizontal ansi lines."
    ///
    /// The cause is glyph substitution. Neither of those characters exists in SF Mono,
    /// so iOS quietly draws them from another font whose advance width is different. The
    /// CELL COUNT was right; the row was physically wider than its 29 cells, so it ran
    /// past the edge and shoved its neighbours out of position. Truncation cannot help —
    /// the row is already wrong before it is clipped, and no column arithmetic fixes a
    /// font the layout engine chose on its own.
    ///
    /// A terminal does not lay out text. It puts one glyph in one cell at a known x and
    /// y, and a glyph that does not fit is clipped rather than allowed to move anything.
    /// Drawing into a Canvas is how that is expressed here: position comes from
    /// arithmetic, never from the text engine, so a substituted glyph is physically
    /// unable to shift the row it sits in.
    ///
    /// ⚠️ ONE VIEW, NOT 406. A 29×14 screen is 406 cells. As SwiftUI views that is a
    /// redraw storm on every chunk of output; as Canvas draw calls it is one view and
    /// one pass.
    /// ─────────────────────────────────────────────────────────────────────────────
    private var grid: some View {
        Canvas(rendersAsynchronously: false) { context, _ in
            let face = TerminalFont(rawValue: fontName) ?? .systemMono
            let glyphFont = face.font(size: fontSize)
            let cw = cellSize.width
            let ch = cellSize.height
            guard cw > 0, ch > 0 else { return }

            for (r, row) in terminal.emulator.grid.enumerated() {
                let y = CGFloat(r) * ch
                for (c, cell) in row.enumerated() {
                    let x = CGFloat(c) * cw
                    let rect = CGRect(x: x, y: y, width: cw, height: ch)

                    // Background first. Inverse swaps the pair, which is what makes
                    // tmux's status bar read as a bar rather than as stray text.
                    let bg = cell.style.inverse ? cell.style.fg : cell.style.bg
                    if case .default = bg {
                        if cell.style.inverse {
                            context.fill(Path(rect), with: .color(.green))
                        }
                    } else {
                        context.fill(Path(rect), with: .color(resolve(bg, fallback: .green)))
                    }

                    if cell.ch == " " { continue }

                    let fgSource = cell.style.inverse ? cell.style.bg : cell.style.fg
                    var fg = resolve(fgSource, fallback: cell.style.inverse
                                     ? Color(white: 0.06) : Color.green)
                    if cell.style.faint { fg = fg.opacity(0.6) }

                    var text = Text(String(cell.ch)).font(glyphFont)
                    if cell.style.bold { text = text.bold() }
                    if cell.style.italic { text = text.italic() }
                    if cell.style.underline { text = text.underline() }

                    // Centred in its own cell: a substituted glyph that is too wide
                    // overhangs symmetrically instead of pushing everything right.
                    context.draw(text.foregroundColor(fg),
                                 at: CGPoint(x: rect.midX, y: rect.midY),
                                 anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    /// Background colour is resolved per cell by the Canvas above.
    private func resolve(_ c: TerminalColor, fallback: Color) -> Color {
        switch c {
        case .default:            return fallback
        case .indexed(let i):     return TerminalPalette.color(i)
        case .rgb(let r, let g, let b):
            return Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
        }
    }

    /// Send the CURRENT grid size to the far side, whether or not it changed here.
    ///
    /// ⛔ THIS CANNOT GO THROUGH `resize(for:)`, AND THAT IS THE WHOLE BUG. That function
    /// returns early when the computed size matches what the emulator already has — a
    /// sensible guard against redundant work, and fatal here. The emulator is sized
    /// during onAppear, BEFORE the connection exists; by the time it goes live nothing
    /// has changed locally, so the guard fires and the PTY is never told anything.
    ///
    /// tmux proved it from the other end: two attached clients, the Mac at 81x20 and the
    /// phone still reporting the 80x24 requested at connect time, with a 33x16 grid on
    /// screen. Everything past row 16 piled onto the last row, which is the doubled
    /// spinner he has been looking at all afternoon.
    ///
    /// Local state and remote state are two different things and must not share one
    /// short-circuit.
    private func pushSizeToFarSide() {
        terminal.resizePTY(rows: terminal.emulator.rows, cols: terminal.emulator.cols)
    }

    /// Re-run the measurement against the last known view size.
    ///
    /// A new face or size changes the cell box, so the grid AND the far side both need
    /// the new column count — repainting at the old one just redraws the wrong shape.
    private func remeasure() {
        let size = lastScreenSize
        guard size.width > 0 else { return }
        DispatchQueue.main.async { resize(for: size) }
    }

    /// Work out how many rows and columns fit, and tell both sides.
    ///
    /// ⚠️ The measuring font is behind a platform check. `UIFont` does not exist on the
    /// Mac and Lighthouse builds for it — SUPPORTED_PLATFORMS lists macosx. Writing this
    /// with UIFont alone compiles cleanly for the phone and breaks the Mac build, which
    /// is the `#if os(iOS)` trap this project has already paid for repeatedly.
    /// How many characters of the current font actually fit across the phone.
    private func phoneColumns(for size: CGSize) -> Int {
        let w = cellSize.width > 0 ? cellSize.width : 8
        let usable = max(size.width - 16, 40)
        return max(Int(usable / w), 12)
    }

    private func resize(for size: CGSize) {
        lastScreenSize = size
        let face = TerminalFont(rawValue: fontName) ?? .systemMono
        let probe = face.platformFont(size: fontSize)
        let cellW = ("0" as NSString).size(withAttributes: [.font: probe]).width
        #if canImport(UIKit)
        let cellH = probe.lineHeight
        #else
        let cellH = probe.ascender - probe.descender + probe.leading
        #endif
        cellSize = CGSize(width: cellW, height: cellH)
        guard cellW > 0, cellH > 0 else { return }
        // ⚠️ ROUND DOWN HARD. The padding is 4pt each side, but a character's ADVANCE
        // and its drawn width are not the same thing, and asking for one column more
        // than fits makes every row wrap — which destroys the grid rather than clipping
        // it. One column of margin costs nothing and removes the whole failure.
        let usable = size.width - 10
        let cols = max(20, Int(usable / cellW) - 1)
        let rows = max(6, Int(size.height / cellH))
        guard cols != terminal.emulator.cols || rows != terminal.emulator.rows else { return }
        terminal.emulator.resize(rows: rows, cols: cols)
        terminal.resizePTY(rows: rows, cols: cols)
        terminal.emulator.clearOutOfRange()
    }

    private var placeholder: String {
        switch terminal.state {
        case .idle:
            // ⚠️ NAME THE CONTROL, NOT THE CATEGORY. This said "Use the menu to connect",
            // which was wrong twice over after Connect moved out of the menu: he had to
            // ask what the slashed bolt was, and the text then sent him to the wrong
            // control. His correction, 2026-09-13: "it is use (...) to configure
            // connections use the lightningbolt to connect."
            return store.selected?.isComplete == true
                ? "Not connected.\n\nTap the lightning bolt to connect."
                : "No machine set up yet.\n\nTap the teletype glyph to set one up, then the lightning bolt to connect."
        case .connecting:  return "Connecting…"
        case .live:        return "Connected. Waiting for output…"
        case .failed(let why): return "Failed:\n\n\(why)"
        }
    }

    /// A one-line truth about the connection.
    ///
    /// Added 2026-09-13 because "no text on screen" has three causes that look the same
    /// from the outside — not connected, connected with nothing arriving, or arriving
    /// and not drawn. Guessing between them cost two builds. The counter is the cheapest
    /// possible instrument and it settles it from a screenshot.

    /// The room's menu, in one place. The navigation bar is hidden on iOS and the
    /// control strip carries this instead; macOS still has a real toolbar. Two copies
    /// of it would drift the moment either gained an item.
    @ViewBuilder private var terminalMenu: some View {
                    Button(terminal.state.isLive ? "Disconnect" : "Connect") {
                        toggleConnection()
                    }

                    // Switching machines is the point of having more than one saved, so
                    // it sits in the menu rather than behind the settings sheet.
                    if store.profiles.count > 1 {
                        Picker("Server", selection: $store.selectedID) {
                            ForEach(store.profiles) { p in
                                Text(p.name.isEmpty ? "Untitled" : p.name).tag(Optional(p.id))
                            }
                        }
                        .disabled(terminal.state.isLive)
                    }

                    // ⛔ "Connections…" IS GONE FROM HERE ON PURPOSE — 2026-09-14. It is
                    // the teletype glyph on the control strip now. Leaving a copy in the
                    // menu would be two doors to one room, and the moment one of them
                    // gained a behaviour the other did not, they would drift.
                    Button("Text Size…") { showingAppearance = true }
                    Divider()
                    // The two keys a terminal is useless without and a phone keyboard
                    // has no way to send.
                    Button("Send Escape") { terminal.sendRaw("\u{1B}") }
                    Button("Send Control-C") { terminal.sendRaw("\u{03}") }
    }

    /// The control strip: everything the navigation bar used to carry, plus the
    /// instruments, on one thin row under the screen.
    ///
    /// His two asks, 2026-09-13, in the same minute: *"the titlebar needs to go if
    /// possible"* and *"but the connect and (...) need to be on the screen."* The second
    /// is the constraint on the first — the bar can go, its controls cannot.
    ///
    /// ⛔ NO BACK CHEVRON — his call, 2026-09-13: *"swipe can handle <."*
    ///
    /// It works because the two gestures are separated in TIME rather than in space: the
    /// swipe-back is disabled only while the terminal is LIVE, which is exactly when a
    /// stray left-edge drag would cost him the session. Disconnected, the swipe is the
    /// system's own and needs nothing from this view.
    ///
    /// ⚠️ SO WHILE CONNECTED THE WAY OUT IS Disconnect, THEN SWIPE. If the pop gate is
    /// ever made unconditional, this room has no exit and a chevron has to come back.
    private var controlStrip: some View {
        HStack(spacing: 8) {
            // ⛔ FIXED SIZE, AND THIS IS WHY. The instruments string is wider than a
            // portrait row, and SwiftUI compressed the LABEL rather than the text beside
            // it — the bolt and the word both vanished. Michael, 2026-09-13: "now im in
            // portrait the lightning bolt is gone."
            //
            // A control that can be squeezed out of existence by a diagnostic is the wrong
            // way round: the diagnostic is the thing that may be cut.
            // ⛔ TWO LINES, THE SAME SIZE, AND SMALLER THAN THEY WERE.
            //
            // His instruction, 2026-09-14: "mb claude is too small next to live ... live
            // should say connected a smaller font and mb claude should be next line same
            // font as connected."
            //
            // The session name was riding in the instruments, at 10pt, beside a 38pt
            // label — so the one word that says WHICH MACHINE he is typing into was the
            // smallest thing on the row. Stacked underneath at the same size, the pair
            // reads as one answer: connected, and to what.
            Button(action: toggleConnection) {
                VStack(alignment: .leading, spacing: 0) {
                    Label(statusLabel, systemImage: statusSymbol)
                        .labelStyle(.titleAndIcon)
                    if let session = terminal.ascii.sessionTitle {
                        Text(session)
                    }
                }
            }
            .buttonStyle(.plain)
            // ⚠️ THE CONTROLS DO NOT WEAR THE DIAGNOSTIC'S FONT. They shared the strip's
            // 11pt monospace, which is right for numbers and far too small for a thing you
            // tap. His words, 2026-09-13: "its so itsy tinnny wheny."
            .font(.system(size: Self.stripStatus))
            .fixedSize()
            .layoutPriority(1)
            .disabled(terminal.state == .connecting)

            // The instruments. They truncate rather than push the controls off the row —
            // on a 24-column phone the row is narrow, and a diagnostic that hides the
            // Connect button would be worse than no diagnostic.
            Text(instruments)
                .font(.system(size: 10, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.secondary)
                .layoutPriority(-1)

            Spacer(minLength: 0)

            Button { draftFocused.toggle() } label: {
                Image(systemName: draftFocused ? "keyboard.chevron.compact.down" : "keyboard")
            }
            .buttonStyle(.plain)
            .font(.system(size: Self.stripGlyph))
            .fixedSize()
            .layoutPriority(1)

            Menu { terminalMenu } label: {
                Image(systemName: "ellipsis.circle")
            }
            .buttonStyle(.plain)
            .font(.system(size: Self.stripGlyph))
            .fixedSize()
            .layoutPriority(1)

            // ⛔ CONNECTIONS LEFT THE (…) MENU — his ruling, 2026-09-14:
            // "i would like the (...) connections moved into the teletype glyph on the
            // same level as the (...) and lightning bolt just like the SC ... the
            // connections cards are opened by the teletype glyph being touched."
            //
            // ⚠️ THE GLYPH IS HIS OWN VOCABULARY, not an import. He named `teletype` for
            // Shell Citadel first — "you can embellish each card with teletype icons" —
            // and the same symbol marks each card in the sheet this opens, so the button
            // and the thing it reaches are the same picture.
            //
            // One tap into the sheet, no menu. A destination two taps deep behind an
            // ellipsis is a destination he has to remember is there.
            Button { showingConnections = true } label: {
                Image(systemName: "teletype")
            }
            .buttonStyle(.plain)
            .font(.system(size: Self.stripGlyph))
            .fixedSize()
            .layoutPriority(1)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.12))
    }

    /// The same controls as `controlStrip`, stacked down the right-hand edge for
    /// landscape. Same actions, same menu — only the axis changes.
    ///
    /// ⚠️ THE INSTRUMENTS ARE STACKED, NOT ROTATED. Rotated text is unreadable at 9pt on a
    /// phone, and these numbers exist to be read off a screenshot.
    private var verticalControlStrip: some View {
        VStack(spacing: 10) {
            // ⛔ ORDER IS HIS, AND IT IS LOAD-BEARING. 2026-09-13: "the keyboard out of the
            // way button pushes the connect off the screen, trade it with the keyboard on
            // to and the lightning on bottom."
            //
            // Landscape is short. When the strip cannot fit, something goes off the edge —
            // and it was Connect, the one control the room exists for. Keyboard at the top,
            // Connect pinned to the BOTTOM past a Spacer, so it is anchored rather than
            // queued: whatever gets squeezed, it is never the bolt.
            Button { draftFocused.toggle() } label: {
                Image(systemName: draftFocused
                      ? "keyboard.chevron.compact.down"
                      : "keyboard")
            }
            .buttonStyle(.plain)

            Menu { terminalMenu } label: {
                Image(systemName: "ellipsis.circle")
            }
            .buttonStyle(.plain)

            // ⛔ BELOW THE (…), AND THAT IS HIS PLACEMENT, NOT A GUESS.
            // 2026-09-14: "landscape put the teletype below the (...)".
            // Portrait runs the same order left-to-right, so the two axes stay learnable
            // as one layout rather than two.
            Button { showingConnections = true } label: {
                Image(systemName: "teletype")
            }
            .buttonStyle(.plain)

            // The instruments, stacked rather than rotated — rotated text is unreadable at
            // this size and these numbers exist to be read off a screenshot.
            VStack(alignment: .leading, spacing: 2) {
                Text("\(terminal.emulator.cols)x\(terminal.emulator.rows)")
                Text("oob \(terminal.emulator.outOfRangeMoves)")
            }
            .font(.system(size: 8, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .layoutPriority(-1)

            Spacer(minLength: 0)

            Button(action: toggleConnection) {
                Image(systemName: statusSymbol)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .layoutPriority(1)
            .disabled(terminal.state == .connecting)
        }
        .font(.system(size: Self.stripGlyphLandscape))
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: Self.landscapeStripWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.12))
    }

    /// The counters, as one string. Kept together so they truncate as a unit.
    private var instruments: String {
        // ⛔ WHICH MACHINE, FIRST. His instruction, 2026-09-14: the status row should
        // "populate the title of the window so the user knows which server they are
        // attached to." The connection profile knows the host; only tmux knows which
        // SESSION on it, and with several sessions on one machine that is the half that
        // tells him where he is actually typing.
        // ⚠️ The session name is NOT repeated here — it is the title at the top of the
        // screen now, and saying it twice on a phone is a line he cannot spare.
        var parts: [String] = ["in \(terminal.charsReceived)",
                     "\(terminal.emulator.cols)x\(terminal.emulator.rows)",
                     "ink \(terminal.emulator.nonBlankCells)",
                     "oob \(terminal.emulator.outOfRangeMoves)",
                     ]
        if !terminal.lastNote.isEmpty { parts.append(terminal.lastNote) }
        return parts.joined(separator: "  ")
    }

    // MARK: - The composer

    /// Always enabled while live, never gated on output arriving. Typing and receiving
    /// are independent — that is the behaviour he asked for by name.
    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Type here", text: $draft)
                .textFieldStyle(.plain)
                .font(font)
                .focused($draftFocused)
                #if os(iOS)
                .textInputAutocapitalization(.sentences)
                #endif
                // Spell checking and predictive text ON, at his request 2026-09-13:
                // "the keyboard needs predictive text and spell checking". They were
                // off because a terminal usually wants bytes untouched — but this field
                // is not a terminal, it is a place a person composes a sentence before
                // sending it, and he is dyslexic. The correction happens BEFORE the
                // send, so nothing untouched ever reaches the far side.
                .autocorrectionDisabled(false)
                // ⛔ RETURN DOES NOTHING. Two rulings, 2026-09-13, in order: "the return
                // sennds the send should only send" — then, when Return was made to insert
                // a line instead: "you can remove the return" / "its not needed."
                //
                // So the field is single-line and Send is still the only way a MESSAGE
                // leaves — the irreversible action needs a deliberate reach, and the
                // obvious key does not take it.
                //
                // ⛔ BUT THE KEY ITSELF IS NOT IDLE ANY MORE. His report, 2026-09-14: "the
                // check mark doesnt press right arrow and return it just makes the
                // keyboard dissappear." The single most common thing his thumb needs is
                // exactly one keystroke — right arrow ACCEPTS the command Claude Code is
                // suggesting — and the key was spending itself dismissing a keyboard he
                // did not ask to dismiss.
                //
                // ⚠️ iOS OWNS THIS KEY'S GLYPH. A custom label cannot be drawn on the
                // system return key; `.go` is the closest word the system offers and it
                // reads as accept-and-run, where a checkmark read as "done typing".
                .submitLabel(.go)
                .onSubmit {
                    terminal.acceptSuggestion()
                    draftFocused = true
                }

            Button("Send", action: sendDraft)
                .buttonStyle(.borderedProminent)
                .disabled(!terminal.state.isLive)
        }
        .padding(8)
    }

    private func sendDraft() {
        let line = draft
        guard !line.isEmpty else { return }
        terminal.send(line)
        // Cleared immediately so the next thought can be typed while the last one is
        // still being read on the other end.
        draft = ""
        draftFocused = true
    }

    // MARK: - Status

    private var statusLabel: String {
        switch terminal.state {
        case .idle:       return "Connect"
        case .connecting: return "Connecting"
        // ⛔ "Connected" AND "Disconnected" — his wording, 2026-09-14: "live should say
        // connected."
        //
        // "Live" is the app describing itself; "Connected" is the answer to the question
        // he is actually asking, which is whether the phone is on the far machine. And
        // "Failed" reads as a verdict with nothing to do about it, where "Disconnected"
        // says where he is — the reason is still printed on the screen underneath.
        case .live:       return "Connected"
        case .failed:     return "Disconnected"
        }
    }

    private var statusSymbol: String {
        switch terminal.state {
        case .idle:       return "bolt.slash"
        case .connecting: return "bolt.badge.clock"
        case .live:       return "bolt.fill"
        case .failed:     return "exclamationmark.triangle"
        }
    }

    private func toggleConnection() {
        if terminal.state.isLive {
            terminal.disconnect()
        } else if let profile = store.selected {
            Task { await terminal.connect(to: profile) }
        }
    }
}

// MARK: - Appearance

/// The monospaced faces that are actually present on iOS.
///
/// Deliberately short. SF Mono cannot be asked for by name on iOS, but
/// `.system(design: .monospaced)` gives it, so that is the default entry. Menlo and
/// Courier New ship with the OS. Naming a font that is not installed does not error —
/// it silently substitutes, which would look like the setting doing nothing.
enum TerminalFont: String, CaseIterable, Identifiable {
    case systemMono = "System Mono"
    case menlo      = "Menlo"
    case courier    = "Courier New"

    var id: String { rawValue }

    func font(size: Double) -> Font {
        switch self {
        case .systemMono: return .system(size: size, design: .monospaced)
        case .menlo:      return .custom("Menlo", fixedSize: size)
        case .courier:    return .custom("Courier New", fixedSize: size)
        }
    }

    /// The SAME face, as a platform font, for measuring.
    ///
    /// ⛔ MEASURE WHAT YOU DRAW. His catch, 2026-09-13: "i think the slider may be
    /// competing with the word wrap." Not competing — DISAGREEING. The column count was
    /// measured with UIFont.monospacedSystemFont no matter which face was selected, so
    /// picking Menlo or Courier sized the grid for SF Mono's advance width and drew with
    /// a different one. Every column was then slightly wrong, and the error accumulated
    /// across the row until it wrapped.
    ///
    /// A named font that is not installed returns nil rather than erroring, so the
    /// fallback is the system mono — the same face `font(size:)` would have drawn after
    /// the system substituted it.
    #if canImport(UIKit)
    func platformFont(size: Double) -> UIFont {
        switch self {
        case .systemMono: return .monospacedSystemFont(ofSize: size, weight: .regular)
        case .menlo:      return UIFont(name: "Menlo", size: size)
                                 ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        case .courier:    return UIFont(name: "Courier New", size: size)
                                 ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
    #else
    func platformFont(size: Double) -> NSFont {
        switch self {
        case .systemMono: return .monospacedSystemFont(ofSize: size, weight: .regular)
        case .menlo:      return NSFont(name: "Menlo", size: size)
                                 ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        case .courier:    return NSFont(name: "Courier New", size: size)
                                 ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
    #endif
}

/// Font face and size — in FIXED STEPS, not a continuous slider.
///
/// His reasoning, 2026-09-13: "we need to incriment the text sizes so it knows the text
/// size so it can anticipate the rows vs colums." A continuous slider produced a new
/// cell width on every tick, and every tick recomputed the column count and resized the
/// PTY — so dragging it made tmux repaint the whole screen dozens of times, at sizes
/// nobody would ever choose. A short ladder of sizes means a small set of known
/// geometries, and the sheet can show which one each size produces BEFORE it is chosen.
///
/// `fixedSize` on the custom fonts is deliberate: these must NOT scale with Dynamic
/// Type, or the size he picks here is not the size he gets.
struct TerminalAppearanceView: View {

    @Binding var fontSize: Double
    @Binding var fontName: String
    /// The screen area the grid has to live in, so the preview can be truthful rather
    /// than theoretical.
    let screenSize: CGSize

    @Environment(\.dismiss) private var dismiss

    /// The ladder, cut to what he can actually read — his measurements, taken off the
    /// phone in his hand on 2026-09-13:
    ///
    ///      8 → 75x67   "too small"
    ///      9 → 67x59
    ///     10 → 60x53
    ///     18 → 33x29   "still small but minimum size from here up"
    ///     24 → 14x22   "i think the largest you can offer"
    ///
    /// ⛔ THE SMALL END IS GONE ON PURPOSE. "16 18 20 and 24 should be the only sizes
    /// available." A size that produces a beautiful 75-column terminal nobody can read is
    /// not a size, it is a trap — and every entry in a picker is a recommendation.
    ///
    /// ⚠️ The tradeoff this exposes is real and not solved by picking a number: 18pt is
    /// where legibility starts and gives 33 columns, while Claude Code formats its output
    /// for the width tmux reports. Landscape is what actually breaks that tie — the same
    /// 18pt across the long edge is roughly seventy columns.
    static let sizes: [Double] = [16, 18, 20, 24]

    private var selection: TerminalFont {
        TerminalFont(rawValue: fontName) ?? .systemMono
    }

    /// What grid this size would actually produce. The same arithmetic the terminal
    /// uses, so the number shown is the number he gets.
    private func geometry(for size: Double) -> (cols: Int, rows: Int)? {
        guard screenSize.width > 0 else { return nil }
        let probe = selection.platformFont(size: size)
        let cellW = ("0" as NSString).size(withAttributes: [.font: probe]).width
        #if canImport(UIKit)
        let cellH = probe.lineHeight
        #else
        let cellH = probe.ascender - probe.descender + probe.leading
        #endif
        guard cellW > 0, cellH > 0 else { return nil }
        return (max(20, Int((screenSize.width - 10) / cellW) - 1),
                max(6, Int(screenSize.height / cellH)))
    }

    var body: some View {
        Form {
            Section("Font") {
                Picker("Face", selection: $fontName) {
                    ForEach(TerminalFont.allCases) { f in
                        Text(f.rawValue).tag(f.rawValue)
                    }
                }
            }

            Section {
                Picker("Size", selection: $fontSize) {
                    ForEach(Self.sizes, id: \.self) { size in
                        HStack {
                            Text(String(Int(size)))
                            if let g = geometry(for: size) {
                                Spacer()
                                Text("\(g.cols)x\(g.rows)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(size)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                InfoSectionHeader("Size", info: "Each size shows the grid it makes, columns by rows.\n\n"
                     + "Eighty columns is a full width terminal. Below thirty, long lines are cut off instead of wrapped.")
            }

            Section("Preview") {
                // A real column ruler, because the only question that matters is how
                // much of a terminal line survives before it is cut.
                Text(String(repeating: "0123456789", count: 8))
                    .font(selection.font(size: fontSize))
                    .lineLimit(1)
                    .foregroundStyle(Color.green)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 0.06))
            }
        }
        .navigationTitle("Text Size")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // A size saved before the ladder was cut — 11, say — matches no row, and an
        // inline Picker with no matching tag simply shows nothing selected. Snap it to
        // the nearest surviving size rather than leaving him looking at a list with no
        // answer in it.
        .onAppear {
            if !Self.sizes.contains(fontSize) {
                fontSize = Self.sizes.min(by: { abs($0 - fontSize) < abs($1 - fontSize) }) ?? 18
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}
