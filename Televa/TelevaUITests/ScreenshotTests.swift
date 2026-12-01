import XCTest

/// 画面写真の撮影専用テスト。iPhone SE (第3世代) の画面サイズで、
/// 大体の画面の見た目を確認するために、手動のワークフロー
/// (screenshots.yml) からだけ実行する。通常の確認
/// (スモークテスト) とは別で、合否ではなく写真を残すのが目的。
/// ワークフロー側で、ガラス対応の OS (iOS 26) と非対応の OS
/// (iOS 26 より前) の両方で同じ撮影を回す。
///
/// 接続先はスモークテストと同じく、起動時の引数で仮サーバーへ
/// 向ける。仮サーバーは撮影用の見本データを返す設定
/// (STUB_SAMPLE_CHANNELS=1) で起動されており、生放送一覧の
/// カテゴリ切り替え、番組表、録画予約まで材料がそろっている。
///
/// 再生はスモークテストと同じく、通信節約の設定をオンにして
/// H.265 (VLCKit) の経路にする (シミュレータでは通常画質の
/// 再生の仕組み (AVPlayer) の時計が進まないという実行環境側の
/// 限界があるため)。
///
/// 生放送一覧だけは、カテゴリ切り替えが見えていることが
/// 撮影の目的そのものなので、表示を必須として確かめる。
/// それ以外は、たどり着けた範囲で撮る (continueAfterFailure)。
final class ScreenshotTests: XCTestCase {

    /// 仮サーバーの接続先 (ワークフローが同じポートで起動する)。
    private let stubBaseURL = "http://127.0.0.1:18080"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += [
            "-viewer_url", stubBaseURL,
            // 通信節約 (H.265) をオンにして、再生を VLCKit の
            // 経路にする (上の説明参照)。
            "-viewer_video_data_saver_mode", "YES",
        ]
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    /// 5つのタブの各画面、録画一覧、設定の主な画面を撮る。
    func testCaptureMainScreens() throws {
        // 起動直後はビデオをみる側。仮サーバーの番組が出るまで待つ。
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

        // ビデオをみる (入口) を撮る。
        tapTab("ビデオをみる")
        _ = programTitle.waitForExistence(timeout: 15)
        attachScreenshot("02-video-home")

        // 録画一覧へ入って撮る。
        enterRecordedList()
        attachScreenshot("03-recorded-list")

        // 番組表を撮る (見本の番組名が出るまで待つ)。
        tapTab("番組表")
        _ = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH '番組表テスト番組'"))
            .firstMatch.waitForExistence(timeout: 30)
        attachScreenshot("04-timetable")

        // 録画予約を撮る (見本の予約番組が出るまで待つ)。
        tapTab("録画予約")
        _ = app.staticTexts["予約テスト番組"].waitForExistence(timeout: 20)
        attachScreenshot("05-reservations")

        // マイページを撮る。
        tapTab("マイページ")
        _ = app.staticTexts["ライブラリ"].waitForExistence(timeout: 15)
        attachScreenshot("06-mypage")

        // 設定の分類一覧を撮る (マイページ右上の歯車から)。
        let gear = app.buttons["設定"]
        if gear.waitForExistence(timeout: 10), gear.isHittable {
            gear.tap()
        }
        _ = app.staticTexts["このアプリの設定"].waitForExistence(timeout: 15)
        attachScreenshot("07-settings-categories")

        // このアプリの設定 (接続先と認証の画面) を撮る。
        tapRow("このアプリの設定")
        _ = app.staticTexts["認証"].waitForExistence(timeout: 15)
        attachScreenshot("08-settings-app")
        tapBack()

        // 画質の設定を撮る。
        tapRow("画質")
        _ = app.staticTexts["テレビの通信節約モード"]
            .waitForExistence(timeout: 15)
        attachScreenshot("09-settings-quality")
        tapBack()

        // 全般の設定を撮る。
        tapRow("全般")
        _ = app.staticTexts["時刻を 28 時間表記で表示する"]
            .waitForExistence(timeout: 15)
        attachScreenshot("10-settings-general")
        tapBack()
    }

    /// 録画プレイヤーと、その設定パネル・再生速度のカード・
    /// 音声パネル (サムネイルの形と映像の形) を撮る。
    func testCaptureRecordedPlayerScreens() throws {
        // 録画一覧から番組を開く (スモークテストと同じ入り方)。
        let programTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            programTitle.waitForExistence(timeout: 30),
            "録画一覧に番組が表示されませんでした")
        programTitle.tap()
        let commentOverlay = app.otherElements["player.commentOverlay"]
        XCTAssertTrue(
            commentOverlay.waitForExistence(timeout: 15),
            "再生画面にコメントの重ね物がありません")

        // 操作帯を出して、再生画面を撮る。
        _ = waitForExistenceWithControls(
            app.buttons["全画面にする"], timeout: 15)
        attachScreenshot("11-player")

        // 設定パネル (1段目) を撮る。
        openSettingsPanel()
        _ = app.buttons["その他"].waitForExistence(timeout: 10)
        attachScreenshot("12-player-settings")

        // 「その他」の中を撮る。
        tapPanelRow("その他")
        _ = app.buttons["項目の一覧へ戻る"].waitForExistence(timeout: 10)
        attachScreenshot("13-player-settings-more")
        // 1段目へ戻る。
        let back = app.buttons["項目の一覧へ戻る"]
        if back.exists, back.isHittable { back.tap() }
        _ = app.buttons["再生速度"].waitForExistence(timeout: 10)

        // 再生速度のカードを撮る。
        tapPanelRow("再生速度")
        _ = app.sliders.firstMatch.waitForExistence(timeout: 10)
        attachScreenshot("14-rate-card")
        // カードの外 (上の暗い部分) を押して閉じる。
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        Thread.sleep(forTimeInterval: 0.8)

        // 音声パネルを開く (入口はパネルが上まで出たサムネイルの形)。
        openSettingsPanel()
        tapPanelRow("音声のみ再生")
        _ = app.buttons["音声モードを閉じる"].waitForExistence(timeout: 10)
        // パネルが上がり切るのを少し待つ。
        Thread.sleep(forTimeInterval: 1.0)
        attachScreenshot("15-audio-panel-thumbnail")

        // 映像の形へ切り替えて撮る (パネルは下がり、映像が見える)。
        tapPanelRow("映像で見る")
        _ = app.buttons["音声のみ"].waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 1.0)
        attachScreenshot("16-audio-panel-video")

        // 音声パネルを閉じる。
        let close = app.buttons["音声モードを閉じる"]
        if close.exists, close.isHittable { close.tap() }
    }

    /// 生放送プレイヤーを撮る。
    func testCaptureLivePlayerScreen() throws {
        _ = app.staticTexts["スモークテスト番組"]
            .waitForExistence(timeout: 30)
        tapTab("テレビをみる")
        let channelName = app.staticTexts["撮影テスト放送"]
        XCTAssertTrue(
            channelName.waitForExistence(timeout: 20),
            "生放送一覧に局が出ませんでした")
        // 先頭の局のタイルを押して再生画面を開く。
        let cell = app.collectionViews.cells.element(boundBy: 0)
        if cell.exists, cell.isHittable {
            cell.tap()
        } else {
            channelName.tap()
        }
        // 操作帯 (全画面ボタン) が出るまで、映像を押して出し直す。
        _ = waitForExistenceWithControls(
            app.buttons["全画面にする"], timeout: 25)
        attachScreenshot("17-live-player")
    }

    // MARK: - 補助

    /// 録画ホームの「もっと見る」から録画一覧へ入る。一覧にだけ
    /// ある「フィルタ」のボタンで判定する (ドラッグ選択の確認と
    /// 同じ入り方)。
    private func enterRecordedList() {
        let filterButton = app.buttons["フィルタ"]
        if filterButton.exists { return }
        let moreButton = app.buttons["もっと見る"].firstMatch
        if moreButton.waitForExistence(timeout: 10) {
            moreButton.tap()
            _ = filterButton.waitForExistence(timeout: 15)
        }
    }

    /// 再生画面の設定パネルを開く。操作帯が隠れている間は
    /// 映像をタップして出し直す。
    private func openSettingsPanel() {
        tapControlsButton(app.buttons["再生中の設定"], timeout: 20)
        _ = app.buttons["画質"].waitForExistence(timeout: 10)
    }

    /// 下のメニューの項目を押す。見つからないときは無理をしない
    /// (撮れる範囲で撮るのが目的のため)。
    private func tapTab(_ title: String) {
        let tab = app.buttons[title]
        if tab.waitForExistence(timeout: 10), tab.isHittable {
            tab.tap()
        }
    }

    /// 設定の分類一覧などの行を押す。ボタンとして出ている場合と、
    /// 文字として出ている場合の両方に対応する。
    private func tapRow(_ title: String) {
        let button = app.buttons[title]
        if button.waitForExistence(timeout: 8), button.isHittable {
            button.tap()
            return
        }
        let text = app.staticTexts[title]
        if text.waitForExistence(timeout: 5), text.isHittable {
            text.tap()
        }
    }

    /// 階層を1つ戻る (ナビゲーションの戻るボタン)。
    private func tapBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 8), back.isHittable {
            back.tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    /// 設定パネルの行を押す (行全体がボタンで、題名が
    /// アクセシビリティの名前になっている)。
    private func tapPanelRow(_ title: String) {
        let row = app.buttons[title]
        if row.waitForExistence(timeout: 8), row.isHittable {
            row.tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    /// 要素が出るまで待つ。出ない間は、操作帯が隠れているせいと
    /// みて映像をタップして出し直す (スモークテストと同じ作り)。
    private func waitForExistenceWithControls(
        _ element: XCUIElement, timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            tapVideoArea()
            Thread.sleep(forTimeInterval: 0.7)
        }
        return element.exists
    }

    /// 操作帯のボタンを押す。隠れていて押せないときは、映像を
    /// タップして操作帯を出してから押し直す。押すときは要素の
    /// 取得で枠を取り、その中心を座標で押す (スモークテストと
    /// 同じ作り。要素そのものを押すと、探し直しの間に操作帯が
    /// 隠れて失敗として記録されるため)。
    private func tapControlsButton(_ element: XCUIElement, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.isHittable,
               let snapshot = try? element.snapshot(), !snapshot.frame.isEmpty {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
                    .withOffset(CGVector(
                        dx: snapshot.frame.midX, dy: snapshot.frame.midY))
                    .tap()
                return
            }
            if !element.exists {
                tapVideoArea()
            }
            Thread.sleep(forTimeInterval: 0.7)
        }
    }

    /// 映像の上の方をタップする (操作帯の出し入れの切り替え)。
    /// 字幕の重ね物の枠を基準にする (スモークテストと同じ)。
    /// 生放送プレイヤーなど重ね物が無い画面では、画面の座標で代用する。
    private func tapVideoArea() {
        let overlay = app.otherElements["player.captionOverlay"]
        if overlay.exists {
            overlay.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        } else {
            app.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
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
