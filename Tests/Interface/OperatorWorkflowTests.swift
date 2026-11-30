import XCTest

final class OperatorWorkflowTests: XCTestCase {
    #if os(iOS)
    func testThemeGalleryOpensItsLayoutsAndReturnsToOverview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()

        let more = app.buttons["workspace-options"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        app.buttons["Presentation themes…"].firstMatch.tap()
        let general = app.buttons.matching(NSPredicate(format: "label == %@", "General")).firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 5), app.debugDescription)
        general.tap()
        let lowerThird = app.buttons["Lower third"].firstMatch
        XCTAssertTrue(lowerThird.waitForExistence(timeout: 5))
        lowerThird.tap()
        XCTAssertTrue(lowerThird.isSelected)
        app.buttons["All galleries"].firstMatch.tap()
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        XCTAssertFalse(lowerThird.exists)
    }

    func testTrailingToolbarOrderAtDifferentWindowWidths() {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        defer { device.orientation = originalOrientation == .unknown ? .portrait : originalOrientation }
        device.orientation = .landscapeLeft

        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let bar = app.navigationBars.firstMatch
        let broadcast = bar.buttons["workspace-broadcast"].firstMatch
        let assistant = bar.buttons["workspace-chat"].firstMatch
        let more = bar.buttons["workspace-options"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        XCTAssertTrue(broadcast.isHittable && assistant.isHittable && more.isHittable)
        XCTAssertEqual(assistant.label, "Ask AI")
        XCTAssertLessThan(broadcast.frame.midX, assistant.frame.midX)
        XCTAssertLessThan(assistant.frame.midX, more.frame.midX)

        let clock = bar.descendants(matching: .any)["workspace-clock"].firstMatch
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height)
        if window.width >= 970 && window.height > 440 {
            XCTAssertTrue(clock.waitForExistence(timeout: 4))
            XCTAssertLessThan(more.frame.midX, clock.frame.minX)
            let screenshot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            screenshot.name = "Wide iPad toolbar"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        } else {
            XCTAssertFalse(clock.exists)
        }
    }

    func testNativeToolbarOpensAndDismissesLyricImport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()

        let more = app.buttons["workspace-options"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.activate()
        app.buttons["Import lyrics…"].firstMatch.activate()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.activate()
        XCTAssertTrue(app.buttons["Slide 1, Title"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(more.exists)
    }
    #endif

    func testToolbarClearsOnlyActiveContentOnTheSelectedDisplay() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()

        let verse = app.buttons["Slide 2, Verse 1"].firstMatch
        let slide = app.buttons["channel-slide"].firstMatch
        let media = app.buttons["channel-media"].firstMatch
        let clearAll = app.buttons["clear-selected-output"].firstMatch
        let title = app.buttons["Slide 1, Title"].firstMatch
        let third = app.buttons["Slide 3, Verse 1"].firstMatch
        XCTAssertTrue(verse.waitForExistence(timeout: 12))
        XCTAssertTrue(slide.exists && media.exists && clearAll.exists)
        XCTAssertFalse(slide.isEnabled)
        XCTAssertFalse(media.isEnabled)
        #if os(macOS)
        for name in ["overlay", "message", "announcement", "stage", "audio"] {
            let indicator = app.buttons["channel-" + name].firstMatch
            XCTAssertTrue(indicator.exists)
            XCTAssertFalse(indicator.isEnabled)
        }
        #endif

        // Click where the inactive indicator is drawn, as a volunteer would.
        let inactiveSlide = slide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        #if os(macOS)
        inactiveSlide.click()
        #else
        inactiveSlide.tap()
        #endif
        XCTAssertTrue(verse.exists)
        XCTAssertFalse(slide.isEnabled)
        third.activate()
        XCTAssertTrue(slide.isEnabled)
        XCTAssertFalse(media.isEnabled, "Jumping to slide 3 must not start slide 1’s media.")
        title.activate()
        third.activate()
        XCTAssertTrue(slide.isEnabled && media.isEnabled)

        func target(_ id: String) {
            let output = app.buttons["target-output-" + id].firstMatch
            #if os(iOS)
            let phoneTabs = app.buttons["Display"].firstMatch
            if phoneTabs.exists { phoneTabs.activate() }
            #endif
            XCTAssertTrue(output.waitForExistence(timeout: 5))
            output.activate()
            #if os(iOS)
            if phoneTabs.exists { app.buttons["Slides"].firstMatch.activate() }
            #endif
        }

        target("stage")
        XCTAssertTrue(slide.isEnabled && media.isEnabled, "Both displays follow Run cues by default.")
        target("main")
        slide.activate()
        XCTAssertTrue(verse.exists)
        XCTAssertFalse(slide.isEnabled)
        XCTAssertTrue(media.isEnabled)
        clearAll.activate()
        XCTAssertFalse(slide.isEnabled)
        XCTAssertFalse(media.isEnabled)

        target("stage")
        XCTAssertTrue(slide.isEnabled && media.isEnabled)
        clearAll.activate()
        XCTAssertFalse(slide.isEnabled)
        XCTAssertFalse(media.isEnabled)
        XCTAssertTrue(verse.exists)
    }

    func testTakingAndAdvancingACue() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()

        let firstVerse = app.buttons["Slide 2, Verse 1"].firstMatch
        XCTAssertTrue(firstVerse.waitForExistence(timeout: 12))
        app.buttons["Slide 1, Title"].firstMatch.activate()
        firstVerse.activate()
        XCTAssertTrue(["Cued", "Live"].contains(firstVerse.value as? String ?? ""), app.debugDescription)
        let nextVerse = app.buttons["Slide 3, Verse 1"].firstMatch
        XCTAssertEqual(nextVerse.value as? String, "Next")

        let next = app.buttons["primary-playback"].firstMatch
        XCTAssertEqual(next.label, "Next slide")
        next.activate()
        XCTAssertTrue(["Cued", "Live"].contains(nextVerse.value as? String ?? ""))
        #if os(macOS)
        XCTAssertEqual(app.buttons["Amazing Grace"].firstMatch.value as? String, "Live")
        XCTAssertEqual(app.buttons["Be Thou My Vision"].firstMatch.value as? String, "Next")
        let assignments = app.menuButtons["assign-playback"].firstMatch
        assignments.activate()
        app.menuItems["Previous slide"].firstMatch.activate()
        XCTAssertEqual(next.label, "Previous slide")
        next.activate()
        XCTAssertTrue(["Cued", "Live"].contains(firstVerse.value as? String ?? ""))
        assignments.activate()
        app.menuItems["First slide of next service item"].firstMatch.activate()
        next.activate()
        XCTAssertEqual(app.buttons["Be Thou My Vision"].firstMatch.value as? String, "Live")
        XCTAssertEqual(app.buttons["Psalm 23"].firstMatch.value as? String, "Next")
        assignments.activate()
        app.menuItems["Next slide"].firstMatch.activate()
        app.buttons["Amazing Grace"].firstMatch.activate()
        nextVerse.activate()
        #endif
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        image.name = "Operator workspace"
        image.lifetime = .keepAlways
        add(image)
    }

    func testAddingScriptureFromTheBundledBible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let bible = app.workspaceControl("Bible")
        XCTAssertTrue(bible.waitForExistence(timeout: 10))
        bible.activate()
        let add = app.buttons["Add to service"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.activate()
        XCTAssertTrue(app.buttons["Slide 1, John 3:16"].firstMatch.waitForExistence(timeout: 6), app.debugDescription)
    }
    func testInlineEditorAndMediaShelf() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        #if os(macOS)
        let announcement = app.buttons["Community announcements"].firstMatch
        if announcement.exists {
            announcement.activate()
            app.buttons["Slide 1, Community"].firstMatch.activate()
            let stage = app.menuButtons["output-content-stage"].firstMatch
            stage.activate()
            app.menuItems["Play selected slide’s media"].firstMatch.activate()
        }
        #endif
        let edit = app.workspaceControl("Edit")
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.activate()
        let addText = app.buttons["editor-add-text"].firstMatch
        XCTAssertTrue(addText.waitForExistence(timeout: 5), app.debugDescription)
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        image.name = "Inline slide editor"
        image.lifetime = .keepAlways
        add(image)
        addText.activate()
        let done = app.buttons["finish-slide-editor"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 4), app.debugDescription)
        done.activate()
        app.workspaceControl("Media").activate()
        XCTAssertTrue(app.buttons["Close media browser"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Close media browser"].firstMatch.activate()
        app.buttons["List view"].firstMatch.activate()
        XCTAssertTrue(app.buttons["Grid view"].firstMatch.exists)
        app.buttons["Grid view"].firstMatch.activate()
        let transitions = app.buttons["Transitions"].firstMatch
        XCTAssertTrue(transitions.exists)
        transitions.activate()
        XCTAssertTrue(app.buttons["Preview"].firstMatch.exists)
        app.buttons["Done"].firstMatch.activate()
    }

}

private extension XCUIApplication {
    func workspaceControl(_ title: String) -> XCUIElement {
        let identifier = "workspace-" + title.lowercased()
        #if os(macOS)
        // AppKit can expose a native toolbar segment as a radio button instead of a button.
        return toolbars.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ OR label == %@", identifier, title)
        ).firstMatch
        #else
        return descendants(matching: .any).matching(identifier: identifier).firstMatch
        #endif
    }
}

private extension XCUIElement {
    func activate() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}

extension OperatorWorkflowTests {
    func testEditingASongInsideTheWorkspace() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let verse = app.buttons["Slide 3, Verse 1"].firstMatch
        XCTAssertTrue(verse.waitForExistence(timeout: 8))
        verse.activate()
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.activate()
        app.buttons["Edit slide 1, Title"].firstMatch.activate()
        let chords = app.buttons["editor-tab-Chords"].firstMatch
        XCTAssertTrue(chords.waitForExistence(timeout: 8))
        let addText = app.buttons["editor-add-text"].firstMatch
        XCTAssertTrue(addText.exists)
        addText.activate()
        let layers = app.buttons["editor-tab-Layers"].firstMatch
        layers.activate()
        XCTAssertTrue(app.buttons["Select New text"].firstMatch.waitForExistence(timeout: 6))
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        image.name = "Slide editor"
        image.lifetime = .keepAlways
        add(image)
        app.buttons["finish-slide-editor"].firstMatch.activate()
        XCTAssertTrue(app.buttons["Slide 2, Verse 1"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(["Cued", "Live"].contains(verse.value as? String ?? ""), "Editing and selecting another draft must preserve the audience slide.")
        XCTAssertFalse(app.buttons["channel-media"].firstMatch.isEnabled)
    }
}

extension OperatorWorkflowTests {
    func testSchedulingAServiceAndFindingItsConnections() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let library = app.buttons["sidebar-library"].firstMatch
        if !library.exists {
            let sidebar = app.buttons["Service sidebar"].firstMatch
            if sidebar.exists { sidebar.activate() }
            else { app.buttons["Service"].firstMatch.activate() }
        }
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        app.buttons["Plan a new service"].firstMatch.activate()
        let title = app.textFields["service-form-name"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        title.activate()
        title.typeText("Saturday rehearsal")
        app.buttons["Create service"].firstMatch.activate()
        let previous = app.buttons["Previous service"].firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        XCTAssertTrue(previous.isEnabled)
        previous.activate()
        XCTAssertTrue(app.buttons["Amazing Grace"].firstMatch.waitForExistence(timeout: 5))
        library.activate()
        app.buttons["Connections"].firstMatch.activate()
        let login = app.buttons["Sign in with Planning Center"].firstMatch
        XCTAssertTrue(login.waitForExistence(timeout: 6), app.debugDescription)
        let configuration = app.textFields["Public client ID"].firstMatch
        if configuration.exists {
            configuration.activate()
            configuration.typeText("local-sign-in-fixture")
            XCTAssertEqual(configuration.value as? String, "local-sign-in-fixture")
            XCTAssertFalse(login.isEnabled)
        }
    }
}


#if os(macOS)
extension OperatorWorkflowTests {
    func testThumbnailSizeChangesContinuouslyWithinOneRowLayout() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        app.buttons["Grid view"].firstMatch.activate()
        let slider = app.sliders["Thumbnail size"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        let grid = app.scrollViews["run-slide-grid"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 6))
        let first = grid.buttons["Slide 1, Title"].firstMatch
        let original = slider.normalizedSliderPosition
        defer { slider.adjust(toNormalizedSliderPosition: original) }
        func firstRow() -> [CGRect] {
            let top = first.frame.minY
            let slides = grid.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Slide "))
            return slides.allElementsBoundByIndex.map(\.frame)
                .filter { !$0.isEmpty && abs($0.minY - top) < 1 }
                .sorted { $0.minX < $1.minX }
        }
        func measureRow(at position: CGFloat, expecting columns: Int) -> CGRect {
            slider.adjust(toNormalizedSliderPosition: position)
            let row = firstRow()
            XCTAssertEqual(row.count, columns, "Column count at zoom \(position)")
            guard let leading = row.first, let trailing = row.last else {
                XCTFail("Missing slide previews at zoom \(position)")
                return .zero
            }
            let leftInset = leading.minX - grid.frame.minX
            let rightInset = grid.frame.maxX - trailing.maxX
            XCTAssertTrue((-1...20).contains(leftInset), "Left margin was \(leftInset) at zoom \(position)")
            XCTAssertTrue((-1...20).contains(rightInset), "Right margin was \(rightInset) at zoom \(position)")
            for (left, right) in zip(row, row.dropFirst()) {
                let gap = right.minX - left.maxX
                XCTAssertTrue((0...20).contains(gap), "Gap between previews was \(gap) at zoom \(position)")
            }
            return leading
        }

        XCTAssertEqual(firstRow().count, 3, "The normal Mac workspace should open with three readable previews.")
        XCTAssertEqual(original, 0.625, accuracy: 0.02)
        let widePane = grid.frame.width
        // Sample both ends of each quarter, then return through the same positions.
        let largeThreeColumnZoom: CGFloat = 0.73
        let samples: [(zoom: CGFloat, columns: Int)] = [
            (0, 5), (0.23, 5), (0.27, 4), (0.48, 4),
            (0.52, 3), (largeThreeColumnZoom, 3), (0.77, 2), (1, 2)
        ]
        var sizes: [CGRect] = []
        for sample in samples {
            let frame = measureRow(at: sample.zoom, expecting: sample.columns)
            if sample.zoom == largeThreeColumnZoom {
                XCTAssertGreaterThanOrEqual(frame.width, app.windows.firstMatch.frame.width * 0.21,
                                            "Each of the three large previews should span at least 21% of the operator window.")
            }
            if let previous = sizes.last {
                XCTAssertGreaterThan(frame.width, previous.width, "Preview width at zoom \(sample.zoom)")
                XCTAssertGreaterThan(frame.height, previous.height, "Preview height at zoom \(sample.zoom)")
            }
            sizes.append(frame)
        }
        for (sample, previous) in zip(samples, sizes).dropLast().reversed() {
            let frame = measureRow(at: sample.zoom, expecting: sample.columns)
            XCTAssertEqual(frame.width, previous.width, accuracy: 1, "Reverse drag at zoom \(sample.zoom)")
            XCTAssertEqual(frame.height, previous.height, accuracy: 1, "Reverse drag at zoom \(sample.zoom)")
        }

        // Opening the media bin takes width from the grid while the window stays put.
        app.workspaceControl("Media").activate()
        let narrowPane = grid.frame.width
        XCTAssertLessThan(narrowPane, widePane - 100)
        slider.adjust(toNormalizedSliderPosition: 0)
        let narrowColumns = firstRow().count
        XCTAssertTrue((2...5).contains(narrowColumns))
        let band = 1 / CGFloat(narrowColumns - 1)
        for index in 0..<(narrowColumns - 1) {
            let columns = narrowColumns - index
            let small = measureRow(at: (CGFloat(index) + 0.1) * band, expecting: columns)
            let large = measureRow(at: (CGFloat(index) + 0.9) * band, expecting: columns)
            XCTAssertGreaterThan(large.width, small.width)
            XCTAssertGreaterThan(large.height, small.height)
        }
        let narrowPair = measureRow(at: 1, expecting: 2)
        XCTAssertLessThan(narrowPair.width, sizes[sizes.count - 1].width)
    }

    func testSetSlideFadeAndDurationFromTheFooter() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let slide = app.buttons["transition-control-slide"].firstMatch
        let media = app.buttons["transition-control-media"].firstMatch
        XCTAssertTrue(slide.waitForExistence(timeout: 8))
        let originalMedia = media.value as? String
        slide.activate()
        let fade = app.buttons["Fade"].firstMatch
        XCTAssertTrue(fade.waitForExistence(timeout: 5))
        fade.activate()
        let duration = app.textFields["Slide duration in seconds"].firstMatch
        duration.activate()
        duration.typeKey("a", modifierFlags: .command)
        duration.typeText("0.7")
        duration.typeKey(.return, modifierFlags: [])
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        image.name = "Slide transition gallery and timing"
        image.lifetime = .keepAlways
        add(image)
        app.buttons["Close transition settings"].firstMatch.activate()
        XCTAssertEqual(slide.value as? String, "Fade · 0.7s")
        XCTAssertEqual(media.value as? String, originalMedia)
    }

    func testSlideAndAssignedMediaInheritTheirPresentationTransitions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let presentation = app.buttons["presentation-transitions"].firstMatch
        XCTAssertTrue(presentation.waitForExistence(timeout: 8))
        presentation.activate()

        let summary = app.staticTexts["transition-override-summary"].firstMatch
        var summaryText: String { summary.value as? String ?? summary.label }
        let customize = app.buttons["transition-customize"].firstMatch
        let useDefault = app.buttons["transition-use-default"].firstMatch
        let close = app.buttons["close-transition-override"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summaryText.hasPrefix("Workspace default"), summary.debugDescription)
        customize.activate()
        app.buttons["transition-shortcut-cut"].firstMatch.activate()
        XCTAssertEqual(summaryText, "Custom · Cut")

        app.buttons["override-channel-media"].firstMatch.activate()
        customize.activate()
        app.buttons["Fade"].firstMatch.activate()
        let inheritedMedia = summaryText.replacingOccurrences(of: "Custom · ", with: "Presentation default · ")
        XCTAssertTrue(inheritedMedia.hasPrefix("Presentation default · Fade"))
        close.activate()

        app.workspaceControl("Edit").activate()
        app.buttons["Edit slide 1, Title"].firstMatch.activate()
        let editCue = app.buttons["editor-slide-transitions"].firstMatch
        editCue.activate()
        XCTAssertEqual(summaryText, "Presentation default · Cut")
        customize.activate()
        app.buttons["transition-shortcut-dissolve"].firstMatch.activate()
        XCTAssertTrue(summaryText.hasPrefix("Custom · Dissolve"), summary.debugDescription)
        useDefault.activate()
        XCTAssertEqual(summaryText, "Presentation default · Cut")

        app.buttons["override-channel-media"].firstMatch.activate()
        XCTAssertEqual(summaryText, inheritedMedia)
        customize.activate()
        app.buttons["transition-shortcut-cut"].firstMatch.activate()
        XCTAssertEqual(summaryText, "Custom · Cut")
        useDefault.activate()
        XCTAssertEqual(summaryText, inheritedMedia)
        close.activate()

        app.buttons["Edit slide 2, Verse 1"].firstMatch.activate()
        editCue.activate()
        XCTAssertEqual(summaryText, "Presentation default · Cut")
        XCTAssertFalse(app.buttons["override-channel-media"].firstMatch.exists)
        close.activate()
        app.buttons["finish-slide-editor"].firstMatch.activate()
        XCTAssertFalse(app.buttons["channel-slide"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["channel-media"].firstMatch.isEnabled)
    }

    func testPreparingAMessageFromTheStageDisplayMenu() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()

        let verse = app.buttons["Slide 2, Verse 1"].firstMatch
        XCTAssertTrue(verse.waitForExistence(timeout: 10))
        app.buttons["Slide 1, Title"].firstMatch.activate()
        verse.activate()

        let stage = app.menuButtons["output-content-stage"].firstMatch
        stage.activate()
        app.menuItems["Prepare content…"].firstMatch.hover()
        let messages = app.menuItems["Messages"].firstMatch
        XCTAssertTrue(messages.waitForExistence(timeout: 5))
        messages.activate()

        let message = app.buttons["channel-message"].firstMatch
        let send = app.buttons["Send to Stage Display"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        let labeledEditor = app.textViews["Message text"].firstMatch
        let editor = labeledEditor.exists ? labeledEditor : app.textViews.firstMatch
        editor.activate()
        editor.typeText("Return to the chorus")
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(message.isEnabled)
        send.activate()
        XCTAssertTrue(message.isEnabled)
        message.activate()
        XCTAssertFalse(message.isEnabled)
        XCTAssertFalse(app.buttons["clear-selected-output"].firstMatch.isEnabled)

        app.buttons["target-output-main"].firstMatch.activate()
        XCTAssertFalse(message.isEnabled)
        XCTAssertTrue(app.buttons["channel-slide"].firstMatch.isEnabled)
        XCTAssertTrue(app.buttons["channel-media"].firstMatch.isEnabled)
    }

    func testDraggingMediaOntoASlideAndIntoThePresentation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        app.workspaceControl("Media").activate()
        let search = app.textFields["Search media"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.activate()
        search.typeText("Forest")
        let asset = app.buttons["media-card-theme:forest"].firstMatch
        let target = app.buttons["Slide 1, Title"].firstMatch
        XCTAssertTrue(asset.waitForExistence(timeout: 7))
        XCTAssertTrue(target.exists)
        asset.click(forDuration: 0.24, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertFalse(app.buttons["channel-media"].firstMatch.isEnabled, "Attaching media by dragging must not play it.")
        app.workspaceControl("Edit").activate()
        XCTAssertTrue(app.buttons["Media, Forest"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.workspaceControl("Run").activate()
        app.buttons["List view"].firstMatch.activate()
        if (search.value as? String) != "Forest" { search.activate(); search.typeText("Forest") }
        let lane = app.descendants(matching: .any)["media-add-slides"].firstMatch
        XCTAssertTrue(lane.waitForExistence(timeout: 5))
        asset.click(forDuration: 0.24, thenDragTo: lane, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(app.buttons["Slide 10, Forest"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["channel-media"].firstMatch.isEnabled)
        asset.activate()
        XCTAssertTrue(app.buttons["channel-media"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["channel-slide"].firstMatch.isEnabled)
        XCTAssertEqual(asset.value as? String, "Playing on Main Auditorium")
        app.buttons["Slide 3, Verse 1"].firstMatch.activate()
        XCTAssertEqual(asset.value as? String, "Playing on Main Auditorium")
    }
}
#endif

#if os(iOS)
extension OperatorWorkflowTests {
    func testTouchTransitionControlsAndInheritance() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let globalSlide = app.buttons["transition-control-slide"].firstMatch
        XCTAssertTrue(globalSlide.waitForExistence(timeout: 8))
        globalSlide.tap()
        app.buttons["transition-shortcut-cut"].firstMatch.tap()
        app.buttons["Close transition settings"].firstMatch.tap()
        XCTAssertEqual(globalSlide.value as? String, "Cut")

        app.buttons["presentation-transitions"].firstMatch.tap()
        let summary = app.staticTexts["transition-override-summary"].firstMatch
        XCTAssertEqual(summary.label, "Workspace default · Cut")
        app.buttons["transition-customize"].firstMatch.tap()
        app.buttons["transition-shortcut-dissolve"].firstMatch.tap()
        XCTAssertTrue(summary.label.hasPrefix("Custom · Dissolve"))
        app.buttons["close-transition-override"].firstMatch.tap()

        let cue = app.buttons["Slide 2, Verse 1"].firstMatch
        cue.press(forDuration: 1.2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Slide transitions")).firstMatch.tap()
        XCTAssertTrue(summary.label.hasPrefix("Presentation default · Dissolve"))
        app.buttons["close-transition-override"].firstMatch.tap()
        XCTAssertFalse(app.buttons["channel-slide"].firstMatch.isEnabled)
    }
}
#endif

#if os(macOS)
extension OperatorWorkflowTests {
    func testCopyPasteSlideWithKeyboardShortcuts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screens-ui-test"]
        app.launch()
        let edit = app.workspaceControl("Edit")
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.activate()
        XCTAssertTrue(app.buttons["editor-add-text"].firstMatch.waitForExistence(timeout: 6))
        app.typeKey("c", modifierFlags: [.command, .shift])
        app.typeKey("v", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.buttons["Edit slide 2, Title"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        app.typeKey("d", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.buttons["Edit slide 3, Title"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
    }
}
#endif
