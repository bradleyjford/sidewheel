// Diagnostics: on in Debug builds. In Release, turn on with
//   defaults write au.bradleyford.Sidewheel DebugLogging -bool YES
// and watch:  log stream --predicate 'subsystem == "au.bradleyford.Sidewheel"' --level info

import Foundation
import os

#if DEBUG
    let debugLogging = true
#else
    let debugLogging = UserDefaults.standard.bool(forKey: "DebugLogging")
#endif
let logger = Logger(subsystem: "au.bradleyford.Sidewheel", category: "debug")
