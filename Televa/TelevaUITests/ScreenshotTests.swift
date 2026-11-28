import XCTest

/// 画面写真の撮影専用テスト。古い iOS での見た目 (標準部品の
/// 昔の見え方) を確認するために、手動のワークフロー
/// (screenshots.yml) からだけ実行する。通常の確認
/// (スモークテスト) とは別で、合否ではなく写真を残すのが目的。
///
/// 接続先はスモークテストと同じく、起動時の引数で仮サーバーへ
/// 向ける。仮サーバーは撮影用の見本チャンネルを返す設定
/// (STUB_SAMPLE_CHANNELS=1) で起動されており、生放送一覧では
/// カテゴリ切り替え (標準の UISegmentedControl) が出る。
///
/// 生放送一覧だけは、カテゴリ切り替えが見えていることが
/// 撮影の目的そのものなので、表示を必須として確かめる。
/// 録画一覧とマイページは、たどり着けた範囲で撮る。
final class ScreenshotTests: XCTestCase {

    /// 仮サーバーの接続先 (ワークフローが同じポートで起動する)。
    private let stubBaseURL = "http://127.0.0.1:18080"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += [
            "-viewer_url", stubBaseURL,
        ]
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testCaptureMainScreens() throws {
        // 起動直後は録画一覧。仮サーバーの番組が出るまで待つ。
        let programTitle = app.staticTexts["スモークテスト番組"]
        _ = programTitle.waitForExistence(timeout: 30)

        // 生放送一覧へ。カテゴリ切り替えが見えることが必須。
        tapTab("テレビをみる")
        let segmented = app.segmentedControls.firstMatch
        XCTAssertTrue(
            segmented.waitForExistence(timeout: 20),
            "生放送一覧にカテゴリ切り替えが表示されませんでした")
        // 局のタイルが出そろうまで待ってから撮る。
        _ = app.staticTexts["撮影テスト放送"].waitForExistence(timeout: 10)
        attachScreenshot("01-live-list")

        // 録画一覧へ戻って撮る。
        tapTab("ビデオをみる")
        _ = programTitle.waitForExistence(timeout: 15)
        attachScreenshot("02-recorded-list")

        // マイページを撮る。
        tapTab("マイページ")
        _ = app.staticTexts["ライブラリ"].waitForExistence(timeout: 15)
        attachScreenshot("03-mypage")
    }

    /// 下のメニューの項目を押す。見つからないときは無理をしない
    /// (撮れる範囲で撮るのが目的のため)。
    private func tapTab(_ title: String) {
        let tab = app.buttons[title]
        if tab.waitForExistence(timeout: 10), tab.isHittable {
            tab.tap()
        }
    }

    /// 画面写真を結果へ添付する (ワークフローが取り出して残す)。
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
