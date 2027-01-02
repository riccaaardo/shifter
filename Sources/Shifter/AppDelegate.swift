import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: ViewerWindowController?
    private var openedInitialURLs: Bool = false
    private var slideshowIntervalItems: [NSMenuItem] = []

    private func ensureWindowController() -> ViewerWindowController {
        if let existing = windowController {
            return existing
        }
        let wc = ViewerWindowController()
        windowController = wc
        buildMenuBar(for: wc)
        return wc
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        _ = ensureWindowController()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let wc = ensureWindowController()

        // Handle CLI file arguments if launched from terminal (e.g. Shifter /path/to/photo.jpg)
        let cliPaths = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if !cliPaths.isEmpty {
            let urls = cliPaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
            openedInitialURLs = true
            wc.open(urls: urls)
            return
        }

        // Wait a tiny beat for Finder's application(_:open:) before showing empty welcome window
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !self.openedInitialURLs {
                let controller = self.ensureWindowController()
                controller.showWindow(nil)
                controller.window?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        openedInitialURLs = true
        let wc = ensureWindowController()
        wc.open(urls: urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            let wc = ensureWindowController()
            wc.showWindow(nil)
            wc.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

    // MARK: - Menu Bar

    private func buildMenuBar(for windowController: ViewerWindowController) {
        let mainMenu = NSMenu()

        // App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Informazioni su Shifter", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Nascondi Shifter", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Nascondi altre", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Mostra tutte", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Esci da Shifter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File Menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeItem("Apri…", action: #selector(ViewerWindowController.promptOpenFiles), key: "o", target: windowController))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Mostra nel Finder", action: #selector(ViewerWindowController.revealInFinder), key: "r", target: windowController))
        fileMenu.addItem(makeItem("Salva rotazione su disco", action: #selector(ViewerWindowController.saveCurrentTransform), key: "s", target: windowController))
        fileMenu.addItem(.separator())
        let trashItem = makeItem("Sposta nel Cestino", action: #selector(ViewerWindowController.moveCurrentToTrash), key: "\u{8}", target: windowController)
        fileMenu.addItem(trashItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Chiudi finestra", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Modifica Menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Modifica")
        editMenu.addItem(makeItem("Annulla eliminazione", action: #selector(ViewerWindowController.undoTrash), key: "z", target: windowController))
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("Copia immagine", action: #selector(ViewerWindowController.copyCurrentImage), key: "c", target: windowController))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // Immagine Menu
        let imageItem = NSMenuItem()
        let imageMenu = NSMenu(title: "Immagine")
        imageMenu.addItem(makeItem("Ruota a destra (90°)", action: #selector(ViewerWindowController.rotateRight), key: "]", target: windowController))
        imageMenu.addItem(makeItem("Ruota a sinistra (90°)", action: #selector(ViewerWindowController.rotateLeft), key: "[", target: windowController))
        imageMenu.addItem(.separator())
        imageMenu.addItem(makeItem("Capovolgi orizzontalmente", action: #selector(ViewerWindowController.flipHorizontal), key: "", target: windowController))
        imageMenu.addItem(makeItem("Capovolgi verticalmente", action: #selector(ViewerWindowController.flipVertical), key: "", target: windowController))
        imageMenu.addItem(.separator())
        imageMenu.addItem(makeItem("Ritaglia… (C)", action: #selector(ViewerWindowController.toggleCropMode), key: "", target: windowController))
        imageMenu.addItem(makeItem("Ridimensiona… (E)", action: #selector(ViewerWindowController.openResizeSheet), key: "", target: windowController))
        imageMenu.addItem(makeItem("Modifica e preset… (A)", action: #selector(ViewerWindowController.toggleEditSidebar), key: "", target: windowController))
        imageMenu.addItem(makeItem("Applica preset a più foto… (B)", action: #selector(ViewerWindowController.openBatchApplySheet), key: "", target: windowController))
        imageMenu.addItem(.separator())
        imageMenu.addItem(makeItem("Ripristina orientamento", action: #selector(ViewerWindowController.resetTransform), key: "", target: windowController))
        imageItem.submenu = imageMenu
        mainMenu.addItem(imageItem)

        // Vista Menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "Vista")
        viewMenu.addItem(makeItem("Zoom avanti", action: #selector(ViewerWindowController.zoomIn), key: "+", target: windowController))
        viewMenu.addItem(makeItem("Zoom indietro", action: #selector(ViewerWindowController.zoomOut), key: "-", target: windowController))
        viewMenu.addItem(makeItem("Adatta alla finestra", action: #selector(ViewerWindowController.zoomToFit), key: "0", target: windowController))
        viewMenu.addItem(makeItem("Dimensioni reali (100%)", action: #selector(ViewerWindowController.zoomActualSize), key: "1", target: windowController))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Barra miniature (T)", action: #selector(ViewerWindowController.toggleFilmstrip), key: "t", target: windowController))
        viewMenu.addItem(makeItem("Cambia overlay informazioni (I)", action: #selector(ViewerWindowController.cycleInfoOverlay), key: "i", target: windowController))
        viewMenu.addItem(makeItem("Nascondi/Mostra barra controlli (Tab)", action: #selector(ViewerWindowController.toggleChromeVisibility), key: "", target: windowController))
        viewMenu.addItem(.separator())
        let fsItem = makeItem("Attiva/Disattiva tutto schermo", action: #selector(ViewerWindowController.toggleFullscreen), key: "f", target: windowController)
        fsItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fsItem)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Naviga Menu
        let navItem = NSMenuItem()
        let navMenu = NSMenu(title: "Naviga")
        navMenu.addItem(makeItem("Immagine successiva", action: #selector(ViewerWindowController.navigateNext), key: "", target: windowController))
        navMenu.addItem(makeItem("Immagine precedente", action: #selector(ViewerWindowController.navigatePrevious), key: "", target: windowController))
        navMenu.addItem(.separator())
        navMenu.addItem(makeItem("Prima immagine", action: #selector(ViewerWindowController.navigateFirst), key: "", target: windowController))
        navMenu.addItem(makeItem("Ultima immagine", action: #selector(ViewerWindowController.navigateLast), key: "", target: windowController))
        navItem.submenu = navMenu
        mainMenu.addItem(navItem)

        // Presentazione Menu
        let slideItem = NSMenuItem()
        let slideMenu = NSMenu(title: "Presentazione")
        slideMenu.addItem(makeItem("Avvia / Ferma presentazione (S)", action: #selector(ViewerWindowController.toggleSlideshow), key: "", target: windowController))
        slideMenu.addItem(.separator())

        let intervals: [(String, TimeInterval)] = [
            ("Intervallo: 2 secondi", 2.0),
            ("Intervallo: 3 secondi", 3.0),
            ("Intervallo: 5 secondi", 5.0),
            ("Intervallo: 10 secondi", 10.0)
        ]
        slideshowIntervalItems = []
        for (title, sec) in intervals {
            let item = NSMenuItem(title: title, action: #selector(selectSlideshowInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(sec)
            item.state = (sec == windowController.slideshowInterval) ? .on : .off
            slideMenu.addItem(item)
            slideshowIntervalItems.append(item)
        }
        slideItem.submenu = slideMenu
        mainMenu.addItem(slideItem)

        // Finestra Menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Finestra")
        windowMenu.addItem(withTitle: "Contrai", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Ridimensiona", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func makeItem(_ title: String, action: Selector, key: String, target: AnyObject?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    @objc private func selectSlideshowInterval(_ sender: NSMenuItem) {
        windowController?.slideshowInterval = TimeInterval(sender.tag)
        for item in slideshowIntervalItems {
            item.state = (item.tag == sender.tag) ? .on : .off
        }
    }
}
