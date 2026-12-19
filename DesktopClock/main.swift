//
//  main.swift
//  DesktopClock
//
//  Created by 旭健作 on 2026/12/19.
//

import Cocoa

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
