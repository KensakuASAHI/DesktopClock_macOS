import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {

    var clockWindow: NSWindow!
    var timeLabel: NSTextField!
    var timer: Timer?
    var statusItem: NSStatusItem! // メニューバー用アイテムを追加


    // スタイル状態
    var currentFont: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 64.0, weight: .regular)
    var currentTextColor: NSColor = .white
    var currentStrokeColor: NSColor = .black
    var currentStrokeWidth: CGFloat = 3.0

    // カラーピッカーが「文字色」と「輪郭線」のどちらを編集中か判別するフラグ
    enum ColorTarget {
        case text
        case stroke
    }
    var activeColorTarget: ColorTarget = .text

    // 保存用のキー定義
    private enum Keys {
        static let windowX = "clock_window_x"
        static let windowY = "clock_window_y"
        static let fontName = "clock_font_name"
        static let fontSize = "clock_font_size"
        static let textColor = "clock_text_color"
        static let strokeColor = "clock_stroke_color"
        static let strokeWidth = "clock_stroke_width"
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // 保存された設定を読み込む
        loadSettings()
        
        // メニューバーのセットアップ
        setupStatusBar()  // 右上の常駐アイコン
        setupMainMenu()  // 左上のアプリメニュー

        let defaults = UserDefaults.standard
        let savedX = defaults.object(forKey: Keys.windowX) != nil ? defaults.double(forKey: Keys.windowX) : 200.0
        let savedY = defaults.object(forKey: Keys.windowY) != nil ? defaults.double(forKey: Keys.windowY) : 200.0
        
        // 仮の矩形を作り、画面内に収まっているか検証・補正する
        let initialSize = NSSize(width: 420, height: 140)
        let safeOrigin = validatedWindowOrigin(for: NSRect(origin: NSPoint(x: savedX, y: savedY), size: initialSize))
        let windowRect = NSRect(origin: safeOrigin, size: initialSize)

        clockWindow = DraggableWindow(
            contentRect: windowRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        clockWindow.isOpaque = false
        clockWindow.backgroundColor = .clear
        // 自前でドラッグ処理するため false に変更
        clockWindow.isMovableByWindowBackground = false
        clockWindow.level = .floating
        clockWindow.collectionBehavior = [.canJoinAllSpaces, .stationary]
        clockWindow.makeKeyAndOrderFront(nil)

        // ウィンドウをドラッグして移動し終えたときに座標を保存する通知を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidMove(_:)),
            name: NSWindow.didMoveNotification,
            object: clockWindow
        )

        // 右クリックを受け取るビューの作成
        let containerView = NSView(frame: NSRect(origin: .zero, size: windowRect.size))
        containerView.menu = createContextMenu()
        clockWindow.contentView = containerView

        // 時計ラベルの作成
        timeLabel = NSTextField(frame: NSRect(x: 0, y: 20, width: 420, height: 100))
        timeLabel.isBezeled = false
        timeLabel.drawsBackground = false
        timeLabel.isEditable = false
        timeLabel.isSelectable = false
        timeLabel.alignment = .center

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowBlurRadius = 3
        timeLabel.shadow = shadow

        containerView.addSubview(timeLabel)
        clockWindow.makeKeyAndOrderFront(nil)

        // 初回描画とサイズ調整
        updateTime()
        adjustWindowSize()

        // タイマーの開始（正秒同期）
        startClockTimer()

        // スリープ復帰通知の監視（NSWorkspace.shared.notificationCenter を使用）
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWakeOrClockChange(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // システム時刻の変更（NTP同期・タイムゾーン変更など）の監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWakeOrClockChange(_:)),
            name: .NSSystemClockDidChange,
            object: nil
        )
        
        // ディスプレイ構成の変更（外部モニターの切断・接続・解像度変更）を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }
    
    // --- タイマーの開始・正秒同期処理 ---

    private func startClockTimer() {
        // 既存のタイマーがあれば破棄してリセット
        timer?.invalidate()
        timer = nil

        // 即座に現在の時刻を描画
        updateTime()

        // 次の正秒（.000秒）までの残り時間を計算してタイマーをスケジュール
        let now = Date().timeIntervalSince1970
        let delayToNextSecond = 1.0 - (now - floor(now))

        DispatchQueue.main.asyncAfter(deadline: .now() + delayToNextSecond) { [weak self] in
            guard let self = self else { return }
            self.updateTime()

            let newTimer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.updateTime()
            }
            // 省電力化のための許容誤差（50ミリ秒〜100ミリ秒程度が目安）
            newTimer.tolerance = 0.05  // 50ms
            RunLoop.main.add(newTimer, forMode: .common)
            self.timer = newTimer
        }
    }

    @objc private func handleWakeOrClockChange(_ notification: Notification) {
        // スリープ復帰直後や時刻変更時に再同期
        startClockTimer()
    }

    
    // --- アプリケーションメニュー（DesktopClock について）の構築 ---

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        
        // 1番目のメニュー項目がシステムによって自動的に太字のアプリ名（DesktopClock）になる
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(
            title: "DesktopClock について",
            action: #selector(showAboutDialog),
            keyEquivalent: ""
        )
        appMenu.addItem(aboutItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(
            title: "DesktopClock を終了",
            action: #selector(quitApp),
            keyEquivalent: "q"
        ))
        
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    @objc private func showAboutDialog() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    
    // --- メニューバー（ステータスバー）の構築 ---
    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "デスクトップ時計")
        }
        // 右クリックメニューと同じ構成のメニューを割り当てる
        statusItem.menu = createContextMenu()
    }
    
    @objc private func screenParametersDidChange(_ notification: Notification) {
        guard let window = clockWindow else { return }
        let safeOrigin = validatedWindowOrigin(for: window.frame)
        
        // 座標が補正された場合のみ移動して保存
        if safeOrigin != window.frame.origin {
            window.setFrameOrigin(safeOrigin)
            // 必要であればここで UserDefaults にも新しい座標を保存
        }
    }
    
    /// 指定したウィンドウ矩形がいずれかの画面内に十分収まっているか確認し、画面外なら補正後の座標を返す
    private func validatedWindowOrigin(for proposedRect: NSRect) -> NSPoint {
        // 1. 現在接続されている全ディスプレイの有効領域（Dockやメニューバーを除く）をチェック
        for screen in NSScreen.screens {
            let visibleFrame = screen.visibleFrame
            // ウィンドウと画面の重なり部分（交差矩形）を取得
            let intersection = visibleFrame.intersection(proposedRect)
            
            // 幅・高さともに50pt以上画面内に入っていれば「ドラッグして掴める状態」とみなしてそのまま採用
            if !intersection.isNull && intersection.width >= 50 && intersection.height >= 50 {
                return proposedRect.origin
            }
        }

        // 2. どの画面にも入っていない場合：メイン画面（またはプライマリ画面）の安全な位置へリセット
        let fallbackScreen = NSScreen.main ?? NSScreen.screens.first
        if let visibleFrame = fallbackScreen?.visibleFrame {
            // 例：画面の左上付近（余白40pt）または中央に配置
            let safeX = visibleFrame.minX + 40
            let safeY = visibleFrame.maxY - proposedRect.height - 40
            return NSPoint(x: safeX, y: safeY)
        }

        // 万が一画面情報が取得できない場合の最終フォールバック
        return NSPoint(x: 200, y: 200)
    }


    // --- 設定の保存・復元処理 ---

    func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(clockWindow.frame.origin.x, forKey: Keys.windowX)
        defaults.set(clockWindow.frame.origin.y, forKey: Keys.windowY)
        defaults.set(currentFont.fontName, forKey: Keys.fontName)
        defaults.set(currentFont.pointSize, forKey: Keys.fontSize)
        defaults.set(currentStrokeWidth, forKey: Keys.strokeWidth)

        if let textData = try? NSKeyedArchiver.archivedData(withRootObject: currentTextColor, requiringSecureCoding: false) {
            defaults.set(textData, forKey: Keys.textColor)
        }
        if let strokeData = try? NSKeyedArchiver.archivedData(withRootObject: currentStrokeColor, requiringSecureCoding: false) {
            defaults.set(strokeData, forKey: Keys.strokeColor)
        }
    }

    func loadSettings() {
        let defaults = UserDefaults.standard

        let savedSize = defaults.object(forKey: Keys.fontSize) != nil ? CGFloat(defaults.double(forKey: Keys.fontSize)) : 64.0
        if let savedFontName = defaults.string(forKey: Keys.fontName),
           let loadedFont = NSFont(name: savedFontName, size: savedSize) {
            currentFont = loadedFont
        } else {
            currentFont = NSFont.monospacedDigitSystemFont(ofSize: savedSize, weight: .regular)
        }

        if defaults.object(forKey: Keys.strokeWidth) != nil {
            currentStrokeWidth = CGFloat(defaults.double(forKey: Keys.strokeWidth))
        }

        if let textData = defaults.data(forKey: Keys.textColor),
           let loadedTextColor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: textData) {
            currentTextColor = loadedTextColor
        }

        if let strokeData = defaults.data(forKey: Keys.strokeColor),
           let loadedStrokeColor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: strokeData) {
            currentStrokeColor = loadedStrokeColor
        }
    }

    @objc func windowDidMove(_ notification: Notification) {
        saveSettings()
    }

    // --- 右クリック・メニューバー共通メニューの構築 ---
    func createContextMenu() -> NSMenu {
        let menu = NSMenu()

        // 文字色メニュー
        let colorMenu = NSMenu()
        let colors: [(String, NSColor)] = [
            ("ホワイト", .white),
            ("ブラック", .black),
            ("シアン", .systemCyan),
            ("グリーン", .systemGreen),
            ("オレンジ", .systemOrange),
            ("ピンク", .systemPink)
        ]
        for (name, color) in colors {
            let item = NSMenuItem(title: name, action: #selector(changeTextColor(_:)), keyEquivalent: "")
            item.representedObject = color
            colorMenu.addItem(item)
        }
        colorMenu.addItem(NSMenuItem.separator())
        colorMenu.addItem(NSMenuItem(title: "カスタムカラーを選択...", action: #selector(openTextColorPicker), keyEquivalent: ""))

        let colorRootItem = NSMenuItem(title: "文字色", action: nil, keyEquivalent: "")
        colorRootItem.submenu = colorMenu
        menu.addItem(colorRootItem)

        // 輪郭線メニュー
        let strokeMenu = NSMenu()
        let strokeWidths: [(String, CGFloat)] = [
            ("なし", 0.0),
            ("細い (1.5pt)", 1.5),
            ("標準 (3.0pt)", 3.0),
            ("太い (5.0pt)", 5.0)
        ]
        for (name, width) in strokeWidths {
            let item = NSMenuItem(title: "太さ: \(name)", action: #selector(changeStrokeWidth(_:)), keyEquivalent: "")
            item.representedObject = width
            strokeMenu.addItem(item)
        }
        strokeMenu.addItem(NSMenuItem.separator())
        let strokeColors: [(String, NSColor)] = [
            ("色: ブラック", .black),
            ("色: ホワイト", .white),
            ("色: ダークグレー", .darkGray)
        ]
        for (name, color) in strokeColors {
            let item = NSMenuItem(title: name, action: #selector(changeStrokeColor(_:)), keyEquivalent: "")
            item.representedObject = color
            strokeMenu.addItem(item)
        }
        strokeMenu.addItem(NSMenuItem(title: "輪郭のカスタムカラーを選択...", action: #selector(openStrokeColorPicker), keyEquivalent: ""))

        let strokeRootItem = NSMenuItem(title: "輪郭線", action: nil, keyEquivalent: "")
        strokeRootItem.submenu = strokeMenu
        menu.addItem(strokeRootItem)

        // フォントサイズメニュー
        let sizeMenu = NSMenu()
        let sizes: [(String, CGFloat)] = [
            ("小 (40pt)", 40),
            ("中 (64pt)", 64),
            ("大 (96pt)", 96)
        ]
        for (name, size) in sizes {
            let item = NSMenuItem(title: name, action: #selector(changeFontSize(_:)), keyEquivalent: "")
            item.representedObject = size
            sizeMenu.addItem(item)
        }
        let sizeRootItem = NSMenuItem(title: "サイズ", action: nil, keyEquivalent: "")
        sizeRootItem.submenu = sizeMenu
        menu.addItem(sizeRootItem)

        // フォントパネル
        menu.addItem(NSMenuItem(title: "フォントを選択...", action: #selector(openFontPanel), keyEquivalent: ""))

        menu.addItem(NSMenuItem.separator())

        // 設定リセット & About & 終了
        menu.addItem(NSMenuItem(title: "設定を初期状態に戻す", action: #selector(resetSettings), keyEquivalent: ""))
        
        menu.addItem(NSMenuItem(title: "DesktopClock について", action: #selector(showAboutDialog), keyEquivalent: ""))

        menu.addItem(NSMenuItem(title: "時計を終了", action: #selector(quitApp), keyEquivalent: "q"))

        return menu
    }

    // --- 2. カラーピッカー処理 ---

    @objc func openTextColorPicker() {
        activeColorTarget = .text
        showColorPanel(initialColor: currentTextColor)
    }

    @objc func openStrokeColorPicker() {
        activeColorTarget = .stroke
        showColorPanel(initialColor: currentStrokeColor)
    }

    func showColorPanel(initialColor: NSColor) {
        NSApp.activate(ignoringOtherApps: true)
        let colorPanel = NSColorPanel.shared
        colorPanel.setTarget(self)
        colorPanel.setAction(#selector(colorPanelChanged(_:)))
        colorPanel.color = initialColor
        colorPanel.showsAlpha = true
        colorPanel.orderFront(nil)
    }

    @objc func colorPanelChanged(_ sender: NSColorPanel) {
        switch activeColorTarget {
        case .text:
            currentTextColor = sender.color
        case .stroke:
            currentStrokeColor = sender.color
        }
        updateTime()
        saveSettings()
    }

    // --- メニューアクション ---

    @objc func changeTextColor(_ sender: NSMenuItem) {
        if let color = sender.representedObject as? NSColor {
            currentTextColor = color
            updateTime()
            saveSettings()
        }
    }

    @objc func changeStrokeWidth(_ sender: NSMenuItem) {
        if let width = sender.representedObject as? CGFloat {
            currentStrokeWidth = width
            updateTime()
            saveSettings()
        }
    }

    @objc func changeStrokeColor(_ sender: NSMenuItem) {
        if let color = sender.representedObject as? NSColor {
            currentStrokeColor = color
            updateTime()
            saveSettings()
        }
    }

    @objc func changeFontSize(_ sender: NSMenuItem) {
        if let size = sender.representedObject as? CGFloat {
            if let newFont = NSFont(name: currentFont.fontName, size: size) {
                currentFont = newFont
            } else {
                currentFont = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
            }
            updateTime()
            adjustWindowSize()
            saveSettings()
        }
    }

    @objc func openFontPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let fontManager = NSFontManager.shared
        fontManager.target = self
        fontManager.setSelectedFont(currentFont, isMultiple: false)
        fontManager.orderFrontFontPanel(self)
    }

    @objc func changeFont(_ sender: NSFontManager?) {
        guard let fontManager = sender else { return }
        currentFont = fontManager.convert(currentFont)
        updateTime()
        adjustWindowSize()
        saveSettings()
    }

    @objc func resetSettings() {
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }

        currentFont = NSFont.monospacedDigitSystemFont(ofSize: 64.0, weight: .regular)
        currentTextColor = .white
        currentStrokeColor = .black
        currentStrokeWidth = 3.0

        clockWindow.setFrameOrigin(NSPoint(x: 200, y: 200))
        updateTime()
        adjustWindowSize()
    }

    func adjustWindowSize() {
        timeLabel.sizeToFit()
        let horizontalPadding: CGFloat = 16
        
        // フォントの実際の数字の高さ（capHeight）を基準に上下の余白を極限まで削る
        let capHeight = currentFont.capHeight
        let descender = abs(currentFont.descender)
        let strokeMargin = currentStrokeWidth * 2
        
        let tightHeight = ceil(capHeight + strokeMargin + 8)
        let newWidth = timeLabel.frame.width + horizontalPadding

        var frame = clockWindow.frame
        frame.size = NSSize(width: newWidth, height: tightHeight)
        clockWindow.setFrame(frame, display: true)

        clockWindow.contentView?.frame = NSRect(origin: .zero, size: frame.size)
        
        // ベースライン位置を調整してウィンドウ内に数字をピッタリ収める
        let yOffset = -descender + (strokeMargin / 2) + 4
        timeLabel.frame = NSRect(
            x: horizontalPadding / 2,
            y: yOffset,
            width: timeLabel.frame.width,
            height: timeLabel.frame.height
        )
    }

    @objc func updateTime() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let timeString = formatter.string(from: Date())

        var attributes: [NSAttributedString.Key: Any] = [
            .font: currentFont,
            .foregroundColor: currentTextColor
        ]

        if currentStrokeWidth > 0 {
            attributes[.strokeColor] = currentStrokeColor
            attributes[.strokeWidth] = -currentStrokeWidth
        }

        timeLabel.attributedStringValue = NSAttributedString(string: timeString, attributes: attributes)

        if timeLabel.frame.width < timeLabel.intrinsicContentSize.width {
            adjustWindowSize()
        }
    }

    @objc func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

// 画面端やメニューバー付近まで自由に移動できるウィンドウクラス
class DraggableWindow: NSWindow {
    private var initialLocation: NSPoint?

    override func mouseDown(with event: NSEvent) {
        initialLocation = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let initialLocation = initialLocation else { return }
        let currentLocation = NSEvent.mouseLocation
        let newOrigin = NSPoint(
            x: currentLocation.x - initialLocation.x,
            y: currentLocation.y - initialLocation.y
        )
        // OS標準の画面端制限をバイパスしてダイレクトに座標を適用
        self.setFrameOrigin(newOrigin)
    }
    
    override func mouseUp(with event: NSEvent) {
            initialLocation = nil
    }
}
