//
//  azooKeyMacTests.swift
//  azooKeyMacTests
//
//  Created by β α on 2021/09/07.
//

import XCTest
@testable import azooKeyMac

class azooKeyMacTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

}

#if AZOOKEY_ISOLATED_TESTS
import AppKit
import Core
import SwiftUI

@MainActor
final class IsolatedHostTests: XCTestCase {
    func testHostDoesNotRunAnInputMethod() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "local.azooKey.tests.azooKeyMac")
        XCTAssertNil(Bundle.main.infoDictionary?["InputMethodConnectionName"])
        XCTAssertFalse(NSApp.delegate is AppDelegate)
        XCTAssertTrue(Config.userDefaults === UserDefaults.standard)
        XCTAssertTrue(AppGroup.memoryDirectoryURL().path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }

    func testSymbolSettingsCanLayoutWithoutOpeningAWindow() {
        let host = NSHostingView(rootView: ATOKSymbolSettings())
        XCTAssertEqual(host.fittingSize, NSSize(width: 520, height: 470))
        XCTAssertNil(host.window)
    }
}
#endif
