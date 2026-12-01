import XCTest

/// 冒烟测试：App 启动后应直接进入 Docker 工作台，Rail 侧栏显示容器列表。
final class WharfSmokeUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testLaunchShowsDockerWorkbench() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            app.staticTexts["容器"].waitForExistence(timeout: 60),
            "启动后应直接进入 Docker 工作台，Rail 侧栏显示容器列表。\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            app.staticTexts["选择一个容器"].waitForExistence(timeout: 20)
                || app.staticTexts["没有找到可用的 Docker Engine"].waitForExistence(timeout: 5),
            "主内容区应展示选择提示或引擎不可用提示。"
        )
    }
}
