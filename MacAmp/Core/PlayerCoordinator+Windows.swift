import Cocoa
import UniformTypeIdentifiers

extension PlayerCoordinator {
    // MARK: - Always On Top & Window Management
    public func setAlwaysOnTop(_ enabled: Bool) {
        persistence.state.isAlwaysOnTop = enabled
        let level: NSWindow.Level = enabled ? .floating : .normal
        mainWindow?.level = level
        eqWindow?.level = level
        plWindow?.level = persistence.state.playlistAlwaysOnTop ? .floating : .normal
        for window in [libraryWindow, albumArtWindow, analyzerWindow, thingerWindow, video?.window, browser?.window] + pluginWindows.allWindows { window?.level = level }
        bringAllWindowsToFront()
        mainView?.alwaysOnTopButton?.isSelected = enabled
    }
    
    /// ⌃⌥A: Always On Top for the playlist editor alone (⌃A covers every other window)
    @objc public func handleTogglePlaylistAlwaysOnTop() {
        persistence.state.playlistAlwaysOnTop.toggle()
        persistence.scheduleSave()
        plWindow?.level = persistence.state.playlistAlwaysOnTop ? .floating : .normal
        bringAllWindowsToFront()
    }

    @objc public func handleToggleVisualizerStudio() {
        toggleVisualizerStudio()
    }
    
    /// Opens or closes the Visualizer Studio (⌃⇧K); in full screen on another Space it is brought back, not closed
    public func toggleVisualizerStudio() {
        if let studio = visualizerStudioWindow, studio.isVisible, studio.isOnActiveSpace {
            visualizerStudioWindow?.orderOut(nil)
            updateActivityState()
        } else {
            startVisualizerStudio()
        }
    }

    func startVisualizerStudio() {
        if visualizerStudioWindow == nil {
            let studio = RetroVisualizerWindow()
            // Where it was left; the first time, centered
            if persistence.state.windowPositions[WindowID.studio.rawValue] != nil {
                studio.setFrame(auxWindowRect(WindowID.studio.rawValue, size: studio.frame.size), display: false)
            }
            visualizerStudioWindow = studio
        }
        guard let win = visualizerStudioWindow else { return }
        // The plug-in selected in Preferences; for the Studio's own row, what it showed last (a built-in or MilkDrop)
        let state = persistence.state
        let last = state.studioPreset.flatMap { $0 == .goom || $0 == .avs ? nil : $0 }
        let preset: StudioVisualizerPreset = state.avsPluginSelected ? .avs : state.goomPluginSelected ? .goom : last ?? state.studioBuiltIn
        if win.studioView.currentPreset != preset { win.studioView.currentPreset = preset }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        updateActivityState()
    }

    func raisePlayerWindows(for keyWindow: WinampWindow) {
        guard let studio = visualizerStudioWindow, studio.isVisible,
              !studio.styleMask.contains(.fullScreen),
              keyWindow === mainWindow || keyWindow === eqWindow || keyWindow === plWindow else { return }
        for window in [plWindow, eqWindow, mainWindow].compactMap({ $0 })
        where window !== keyWindow && window.isVisible && window.isOnActiveSpace && !window.isMiniaturized {
            window.orderFront(nil)
        }
        keyWindow.orderFront(nil)
    }
    
    /// Brings all currently visible MacAmp windows to the front in proper z-order (Playlist -> Equalizer -> MainWindow)
    /// without allowing secondary windows to drop behind other desktop applications when switching window levels or activating.
    public func bringAllWindowsToFront() {
        if let main = mainWindow, main.isMiniaturized || isDeminiaturizing {
            return
        }
        
        let keyWin = NSApp.keyWindow
        
        // Library, Video, Minibrowser, plug-in windows and the Studio come up too, under the player, or they stay behind other apps
        for aux in [libraryWindow, albumArtWindow, analyzerWindow, thingerWindow, video?.window, browser?.window, visualizerStudioWindow] + pluginWindows.allWindows {
            if let aux, aux.isVisible, !aux.isMiniaturized { aux.orderFront(nil) }
        }
        if persistence.state.isPlaylistVisible, let pl = plWindow, !pl.isMiniaturized {
            pl.orderFront(nil)
        }
        if persistence.state.isEqWindowVisible, let eq = eqWindow, !eq.isMiniaturized {
            eq.orderFront(nil)
        }
        if let main = mainWindow, !main.isMiniaturized {
            main.orderFront(nil)
        }
        
        windowManager.updateAdjacencies()
        windowManager.clampToScreen()
        
        if let key = keyWin as? WinampWindow {
            key.makeKeyAndOrderFront(nil)
        } else {
            mainWindow?.makeKeyAndOrderFront(nil)
        }
    }
    
    /// Minimizes the main player window and immediately hides auxiliary windows so they never linger.
    public func minimizeAll() {
        isDeminiaturizing = false
        eqWindow?.orderOut(nil)
        plWindow?.orderOut(nil)
        hideAuxWindowsForMinimize()
        mainWindow?.miniaturize(nil)
    }

    /// In Winamp the other windows belong to the main one: they go into the Dock with the player and come back with it
    func hideAuxWindowsForMinimize() {
        let open = ([libraryWindow, albumArtWindow, analyzerWindow, thingerWindow, video?.window, browser?.window, visualizerStudioWindow] + pluginWindows.allWindows).compactMap { $0 }
            .filter { $0.isVisible && !$0.isMiniaturized && !$0.styleMask.contains(.fullScreen) }
        hiddenByMinimize += open
        open.forEach { $0.orderOut(nil) }
        pluginWindows.syncVisibility()
    }

    func restoreAuxWindowsAfterMinimize() {
        hiddenByMinimize.forEach { $0.orderFront(nil) }
        hiddenByMinimize = []
        pluginWindows.syncVisibility()
    }

    /// Open, or put away with the minimized player (what to remember on quit)
    func isOpen(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.isVisible || hiddenByMinimize.contains { $0 === window }
    }
    
    // MARK: - NSWindowDelegate
    public func windowWillMiniaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win == mainWindow else { return }
        isDeminiaturizing = false
        eqWindow?.orderOut(nil)
        plWindow?.orderOut(nil)
        hideAuxWindowsForMinimize()
    }
    
    public func windowDidMiniaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win == mainWindow else { return }
        isDeminiaturizing = false
        eqWindow?.orderOut(nil)
        plWindow?.orderOut(nil)
    }
    
    public func windowDidDeminiaturize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win == mainWindow else { return }
        isDeminiaturizing = false
        restoreAuxWindowsAfterMinimize()
        bringAllWindowsToFront()
    }
    
    // MARK: - Shade Mode Toggles
    /// PLAY / SEEK and the other Wasabi actions a .wal button can name.
    func performModernAction(_ action: String, fraction: Double?) {
        switch action {
        case "PLAY": handlePlay()
        case "PAUSE": handlePause()
        case "STOP": handleStop()
        case "PREV", "PREVIOUS": playPrevious()
        case "NEXT": playNext()
        case "EJECT": openFileDialog()
        case "EQ":
            mainView.eqToggle.isOn.toggle()
        case "EQ_TOGGLE":
            eqView.onToggle.isOn.toggle()
        case "PE", "PE_TOGGLE", "PLAYLIST":
            mainView.plToggle.isOn.toggle()
        case "SEEK":
            if let fraction { seek(to: audioEngine.fileDuration * fraction) }
        case "VOLUME":
            if let fraction { setVolume(fraction) }
        case "VOLUME_UP": setVolume(audioEngine.volume + 0.05)
        case "VOLUME_DOWN": setVolume(audioEngine.volume - 0.05)
        case "PAN":
            if let fraction { setBalance(fraction * 2 - 1) }
        case "CLOSE": mainWindow.close()
        case "MINIMIZE": mainWindow.miniaturize(nil)
        default:
            break
        }
    }

    /// A .wal replaces the fixed 275×116 main window. Classic skins put it back.
    func applySkinWindowSize() {
        if let modern = skinManager.currentSkin?.modern {
            mainView.setModernActive(true)
            windowManager.setLogicalSize(.main, NSSize(width: modern.size.width, height: modern.size.height))
        } else {
            mainView.setModernActive(false)
            let height = mainView.isShadeMode ? AppConstants.Window.shadeHeight : AppConstants.Window.height
            windowManager.setLogicalSize(.main, NSSize(width: AppConstants.Window.width, height: height))
        }
        if let equalizer = skinManager.currentSkin?.modernEqualizer {
            eqView.setModernActive(true)
            windowManager.setLogicalSize(.equalizer, NSSize(width: equalizer.size.width, height: equalizer.size.height))
        } else {
            eqView.setModernActive(false)
            let height = eqView.isShadeMode ? AppConstants.Window.shadeHeight : AppConstants.Window.height
            windowManager.setLogicalSize(.equalizer, NSSize(width: AppConstants.Window.width, height: height))
        }
        if let playlist = skinManager.currentSkin?.modernPlaylist {
            plView.setModernActive(true)
            if !playlist.stretches {
                windowManager.setLogicalSize(.playlist, NSSize(width: playlist.size.width, height: playlist.size.height))
            }
        } else {
            plView.setModernActive(false)
        }
        syncAnalyzerWindow()
        syncThingerWindow()
        updateWindowMasks()
    }

    /// Which skinned window a button belongs to. SWITCH stays inside that window.
    enum SkinControlSource {
        case player, equalizer, analyzer, thinger, frame
    }

    /// A button or knob from a .wal skin.
    func applySkinControl(action: String, param: String?, fraction: Double?, source: SkinControlSource, frame: CGRect = .zero) {
        switch action {
        case "SWITCH":
            guard let param else { return }
            switch source {
            case .player:
                guard skinManager.currentSkin?.showPlayerLayout(param) == true, let layout = skinManager.currentSkin?.modern else { return }
                windowManager.setLogicalSize(.main, NSSize(width: layout.size.width, height: layout.size.height))
                mainView.needsDisplay = true
            case .equalizer:
                guard skinManager.currentSkin?.showEqualizerLayout(param) == true, let layout = skinManager.currentSkin?.modernEqualizer else { return }
                windowManager.setLogicalSize(.equalizer, NSSize(width: layout.size.width, height: layout.size.height))
                eqView.needsDisplay = true
            case .analyzer: switchAnalyzer(to: param)
            case .thinger: switchThinger(to: param)
            case .frame: break
            }
        case "TOGGLE":
            switch param {
            case "analyzer": toggleAnalyzerWindow()
            case "thinger": toggleThingerWindow()
            case "eq": handleToggleEqualizer()
            case "guid:ml": handleToggleLibrary()
            case "guid:avs": toggleVisualizerStudio()
            case let value? where value.contains("f0816d7b"): handleToggleVideo()
            case let value? where value.contains("b397a4ce"): showPreferencesWindow()
            default: break
            }
        case "SYSMENU":
            buildWinampMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        case "CONTROLMENU":
            buildPlaybackMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        case "TRACKINFO":
            showTrackInfoWindow()
        case "VIS_PREV": stepVisualization(by: -1)
        case "VIS_NEXT": stepVisualization(by: 1)
        case "VIS_MENU":
            startVisualizerStudio()
            guard let view = visualizerStudioWindow?.studioView,
                  let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return }
            view.menu(for: event)?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        case "VIS_FS":
            startVisualizerStudio()
            visualizerStudioWindow?.toggleFullScreen(nil)
        case "CROSSFADE":
            let limit = Double(param ?? "10") ?? 10
            let seconds = min(limit, max(0, (fraction ?? 0) * limit))
            persistence.state.crossfadeSeconds = seconds
            audioEngine.crossfadeDuration = seconds
            persistence.scheduleSave()
        default:
            performModernAction(action, fraction: fraction)
        }
        advanceStackedButton(frame, source)
    }

    private func layout(for source: SkinControlSource) -> ModernLayout? {
        switch source {
        case .player: return skinManager.currentSkin?.modern
        case .equalizer: return skinManager.currentSkin?.modernEqualizer
        case .analyzer: return skinManager.currentSkin?.modernAnalyzer
        case .thinger: return skinManager.currentSkin?.modernThinger
        case .frame: return skinManager.currentSkin?.modernComponent
        }
    }

    /// The gold skin piles several window buttons on one rectangle. A click uses the one showing, then reveals the next.
    private func advanceStackedButton(_ frame: CGRect, _ source: SkinControlSource) {
        guard let skin = skinManager.currentSkin, let layout = layout(for: source),
              layout.alternateIndex(matching: frame) != nil else { return }
        skin.alternateButton += 1
        switch source {
        case .player: mainView.needsDisplay = true
        case .equalizer: eqView.needsDisplay = true
        case .analyzer: analyzerView?.needsDisplay = true
        case .thinger: thingerView?.needsDisplay = true
        case .frame: break
        }
    }

    /// Shows the skin's analyzer under the player. Closing it keeps it closed until the skin changes.
    func syncAnalyzerWindow() {
        guard let layout = skinManager.currentSkin?.modernAnalyzer else {
            analyzerWindow?.orderOut(nil)
            updateActivityState()
            return
        }
        let size = NSSize(width: layout.size.width, height: layout.size.height)
        if analyzerWindow == nil {
            let window = WinampWindow(windowID: .analyzer, contentRect: analyzerRect(size))
            let view = AnalyzerWindowView()
            view.onClose = { [weak self] in self?.hideAnalyzerWindow() }
            window.contentView = view
            window.updateContentScale(windowManager.scale(for: .analyzer), logicalSize: size)
            analyzerWindow = window
            analyzerView = view
        }
        windowManager.setLogicalSize(.analyzer, size)
        analyzerWindow?.level = persistence.state.isAlwaysOnTop ? .floating : .normal
        if analyzerClosed {
            analyzerWindow?.orderOut(nil)
        } else {
            analyzerWindow?.orderFront(nil)
        }
        updateActivityState()
    }

    /// A skin button named SWITCH: `analyzer.mini`, `analyzer.matrix`, `analyzer.normal.blue`, and the other analyzer layouts.
    func switchAnalyzer(to name: String) {
        guard skinManager.currentSkin?.showAnalyzerLayout(name) == true else { return }
        analyzerClosed = false
        syncAnalyzerWindow()
    }

    func hideAnalyzerWindow() {
        analyzerClosed = true
        saveAuxFrame(analyzerWindow, WindowID.analyzer.rawValue)
        analyzerWindow?.orderOut(nil)
        updateActivityState()
    }

    /// Saved position, else directly under the main window so it docks with the player.
    private func analyzerRect(_ size: NSSize) -> NSRect {
        if persistence.state.windowPositions[WindowID.analyzer.rawValue] != nil {
            return auxWindowRect(WindowID.analyzer.rawValue, size: size)
        }
        let scaled = WindowLayoutManager.scaled(size)
        let main = mainWindow?.frame ?? NSRect(x: 100, y: 400, width: 275, height: 116)
        return NSRect(x: main.minX, y: main.minY - scaled.height, width: scaled.width, height: scaled.height)
    }

    func toggleAnalyzerWindow() {
        if analyzerWindow?.isVisible == true, !analyzerClosed { hideAnalyzerWindow() }
        else { analyzerClosed = false; syncAnalyzerWindow() }
    }

    func syncThingerWindow() {
        guard let layout = skinManager.currentSkin?.modernThinger else {
            thingerWindow?.orderOut(nil)
            return
        }
        let size = NSSize(width: layout.size.width, height: layout.size.height)
        if thingerWindow == nil {
            let window = WinampWindow(windowID: .thinger, contentRect: auxWindowRect(WindowID.thinger.rawValue, size: size))
            let view = AnalyzerWindowView()
            view.thinger = true
            view.onClose = { [weak self] in self?.hideThingerWindow() }
            window.contentView = view
            window.updateContentScale(windowManager.scale(for: .thinger), logicalSize: size)
            thingerWindow = window
            thingerView = view
        }
        windowManager.setLogicalSize(.thinger, size)
        thingerWindow?.level = persistence.state.isAlwaysOnTop ? .floating : .normal
        if thingerClosed { thingerWindow?.orderOut(nil) } else { thingerWindow?.orderFront(nil) }
    }

    func switchThinger(to name: String) {
        guard skinManager.currentSkin?.showThingerLayout(name) == true else { return }
        thingerClosed = false
        syncThingerWindow()
    }

    func toggleThingerWindow() {
        if thingerWindow?.isVisible == true, !thingerClosed { hideThingerWindow() }
        else { thingerClosed = false; syncThingerWindow() }
    }

    private func stepVisualization(by delta: Int) {
        startVisualizerStudio()
        guard let view = visualizerStudioWindow?.studioView else { return }
        let list = StudioVisualizerPreset.allCases
        let index = list.firstIndex(of: view.currentPreset) ?? 0
        view.currentPreset = list[(index + delta + list.count) % list.count]
    }

    func hideThingerWindow() {
        thingerClosed = true
        saveAuxFrame(thingerWindow, WindowID.thinger.rawValue)
        thingerWindow?.orderOut(nil)
    }

    public func toggleMainShade() {
        if skinManager.currentSkin?.modern != nil { return }
        let newShade = !mainView.isShadeMode
        let newH: CGFloat = newShade ? AppConstants.Window.shadeHeight : AppConstants.Window.height
        windowManager.handleWindowHeightChange(id: .main, newHeightUnscaled: newH)
        mainView.isShadeMode = newShade
        
        mainView.needsLayout = true
        mainView.layoutSubtreeIfNeeded()
        mainView.needsDisplay = true
        mainView.subviews.forEach { $0.needsDisplay = true }
        
        persistence.state.isMainWindowShade = newShade
        persistence.saveSession()
        updateWindowMasks()
    }
    
    public func toggleEqShade() {
        if skinManager.currentSkin?.modernEqualizer != nil { return }
        let newShade = !eqView.isShadeMode
        let newH: CGFloat = newShade ? AppConstants.Window.shadeHeight : AppConstants.Window.height
        windowManager.handleWindowHeightChange(id: .equalizer, newHeightUnscaled: newH)
        eqView.isShadeMode = newShade
        
        eqView.needsLayout = true
        eqView.layoutSubtreeIfNeeded()
        eqView.needsDisplay = true
        eqView.subviews.forEach { $0.needsDisplay = true }
        
        persistence.state.isEqWindowShade = newShade
        persistence.saveSession()
        updateWindowMasks()
    }
    
    public func togglePlShade() {
        if skinManager.currentSkin?.modernPlaylist != nil { return }
        let newShade = !plView.isShadeMode
        let savedHeight = CGFloat(persistence.state.playlistWindowSize.last ?? 0)
        let newH = newShade ? AppConstants.Window.shadeHeight : max(AppConstants.Window.height, savedHeight)
        plView.isShadeMode = newShade
        windowManager.handleWindowHeightChange(id: .playlist, newHeightUnscaled: newH)
    }
    
    // MARK: - Double Size Toggle (1x / 2x)
    public func setScale(_ factor: ScaleFactor) {
        windowManager.setScale(factor.scale)
        mainView?.doubleSizeButton.isSelected = factor == .x2
        persistence.state.scaleFactor = factor
        persistence.saveSession()
        updateWindowMasks()
        MainMenuManager.shared.updateStates()
    }
    
    public func setEqDoubleSizeLinked(_ linked: Bool) {
        persistence.state.eqDoubleSizeLinked = linked
        setScale(persistence.state.scaleFactor)
    }

    public func toggleDoubleSize() {
        setScale(persistence.state.scaleFactor.toggle)
    }

    func setInterfaceScale(_ scale: InterfaceScale) {
        guard persistence.state.interfaceScale != scale else { return }
        persistence.state.interfaceScale = scale
        setScale(persistence.state.scaleFactor)
        visualizerStudioWindow?.updateInterfaceScale()
    }
    
    // MARK: - Window Masking & Transparency
    /// Applies skin-defined transparency masks from REGION.TXT to MainWindow and EqualizerWindow.
    public func updateWindowMasks() {
        let region = skinManager.currentSkin?.region
        let mainPath = mainView.isShadeMode ? region?.windowShadeMask : region?.normalMask
        let eqPath = eqView.isShadeMode ? region?.equalizerShadeMask : region?.equalizerMask
        
        Self.applyWindowMask(path: mainPath, to: mainView)
        Self.applyWindowMask(path: eqPath, to: eqView)
    }
    
    static func applyWindowMask(path: CGPath?, to view: NSView) {
        guard let path = path else {
            view.layer?.mask = nil
            view.window?.invalidateShadow()
            return
        }
        
        let maskLayer = CAShapeLayer()
        maskLayer.frame = view.bounds
        maskLayer.fillColor = NSColor.black.cgColor
        maskLayer.fillRule = .nonZero
        maskLayer.path = path
        view.layer?.mask = maskLayer
        view.window?.invalidateShadow()
    }
}
