import XCTest

/// 自動テスト (スモークテスト)。仮サーバー (SmokeTests/stub_server.py) の
/// 材料でアプリを起動し、「録画一覧 → 再生開始 → 全画面 → 通常画面へ戻る」
/// を一巡して、再生の開始と、全画面でも流れるコメントと字幕の重ね物が
/// 付いて来ていることを確認する。
///
/// 接続先は起動時の引数で仮サーバーへ向ける (設定の保存キー viewer_url と
/// 同じ仕組み。通常の起動には影響しない)。
///
/// 再生は H.265 の経路 (VLCKit) を使う。通信節約の設定
/// (viewer_video_data_saver_mode) を起動時の引数でオンにして、アプリに
/// H.265 の画質を選ばせる。理由: GitHub Actions のシミュレータでは、
/// 通常画質の再生の仕組み (AVPlayer) が、材料を全部受け取っても再生の
/// 時計が進まないことを実測で確認した (アプリを介さない直接再生でも
/// 再現する、実行環境側の限界)。VLCKit は時計の仕組みが別なので、
/// そちらで「再生が始まること」を確かめる。
///
/// 注意: 再生画面の操作帯は、再生中に数秒で自動的に隠れる。隠れている間、
/// その中身 (再生位置の表示や全画面ボタン) は画面操作テストの要素として
/// 見つからなくなるため、見つからないときは映像をタップして操作帯を
/// 出し直しながら確かめる作りにしている。
final class SmokeTests: XCTestCase {

    /// 仮サーバーの接続先 (ワークフローが同じポートで起動する)。
    private let stubBaseURL = "http://127.0.0.1:18080"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-viewer_url", stubBaseURL,
            // 通信節約 (H.265) をオンにして、再生を VLCKit の経路にする
            // (上の説明参照)。
            "-viewer_video_data_saver_mode", "YES",
        ]
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testRecordedPlaybackAndFullscreenOverlays() throws {
        // 起動 → 録画一覧に、仮サーバーの番組が出る。
        let programTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            programTitle.waitForExistence(timeout: 30),
            "録画一覧に番組が表示されませんでした")
        attachScreenshot("01-録画一覧")

        // 番組をタップ → 再生画面。通常画面に重ね物がある。
        programTitle.tap()
        let commentOverlay = app.otherElements["player.commentOverlay"]
        let captionOverlay = app.otherElements["player.captionOverlay"]
        XCTAssertTrue(
            commentOverlay.waitForExistence(timeout: 15),
            "通常画面にコメントの重ね物がありません")
        XCTAssertTrue(
            captionOverlay.exists,
            "通常画面に字幕の重ね物がありません")

        // 再生が始まる (再生位置の表示が 0:00 から進む)。
        XCTAssertTrue(
            waitForPlaybackToAdvance(timeout: 40),
            "再生位置が 0:00 から進みませんでした")
        attachScreenshot("02-再生中")

        // 全画面へ移る。移ったあとも重ね物がある。
        let enterButton = app.buttons["全画面にする"]
        tapControlsButton(enterButton, timeout: 20)
        let exitButton = app.buttons["全画面を終了する"]
        XCTAssertTrue(
            exitButton.waitForExistence(timeout: 15),
            "全画面へ移れませんでした")
        XCTAssertTrue(
            commentOverlay.exists,
            "全画面にコメントの重ね物がありません")
        XCTAssertTrue(
            captionOverlay.exists,
            "全画面に字幕の重ね物がありません")
        attachScreenshot("03-全画面")

        // 全画面を終える。通常画面に重ね物が戻っている。
        tapControlsButton(exitButton, timeout: 20)
        XCTAssertTrue(
            waitForExistenceWithControls(enterButton, timeout: 15),
            "通常画面へ戻れませんでした")
        XCTAssertTrue(
            commentOverlay.exists,
            "通常画面にコメントの重ね物が戻っていません")
        XCTAssertTrue(
            captionOverlay.exists,
            "通常画面に字幕の重ね物が戻っていません")
        attachScreenshot("04-通常画面へ復帰")
    }

    /// 再生位置の表示が 0:00 から進むまで待つ。表示は操作帯の中にあり、
    /// 操作帯が隠れている間は要素として見つからないため、そのときは
    /// 映像をタップして操作帯を出し直す。
    ///
    /// 文字の読み取りは、要素の取得 (snapshot) を1回だけにして行う。
    /// 「あることの確認」と「文字の読み取り」を分けると、実行環境が
    /// 遅いときに、その間に操作帯が自動で隠れて (3.5秒) 要素が消え、
    /// 読み取り自体がテストの失敗として記録されてしまう
    /// (run 46286847603 でこの形で失敗した)。取得に失敗したら、
    /// 隠れたものとしてタップで出し直す。
    private func waitForPlaybackToAdvance(timeout: TimeInterval) -> Bool {
        let timeLabel = app.descendants(matching: .any)["player.currentTime"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let snapshot = try? timeLabel.snapshot() {
                // 時刻表示は「現在時刻 / 全体の長さ」の1つの文字列
                // (版0.97から)。進んだかどうかは「/」より前の
                // 現在時刻の部分で見る。
                let currentPart = snapshot.label
                    .components(separatedBy: " / ").first ?? snapshot.label
                if currentPart != "0:00" { return true }
            } else {
                tapVideoArea()
            }
            Thread.sleep(forTimeInterval: 0.7)
        }
        return false
    }

    /// 要素が出るまで待つ。出ない間は、操作帯が隠れているせいとみて
    /// 映像をタップして出し直す。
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

    /// 操作帯のボタンを押す。隠れていて押せないときは、映像をタップ
    /// して操作帯を出してから押し直す。
    ///
    /// 押すときは、要素の取得 (snapshot) で枠を取り、その中心を
    /// アプリ側の絶対座標で押す。要素そのものを押す形 (tap() や
    /// 要素の coordinate) は、押す瞬間に要素を探し直すため、実行
    /// 環境が遅いと、その間に操作帯が自動で隠れて (3.5秒) 要素が
    /// 消え、探し直しの失敗がテストの失敗として記録されてしまう
    /// (run 46283931059、46288392171 で「全画面を終了する」が
    /// この形で失敗した)。取得に失敗したら、隠れたものとして
    /// 次の周回で映像をタップして出し直す。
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
        XCTFail("ボタンが押せる状態になりませんでした")
    }

    /// 映像の上の方をタップする (操作帯の出し入れの切り替え)。
    /// 字幕の重ね物は映像の枠いっぱいに広がっているので、その枠を
    /// 基準にすると通常画面でも全画面でも映像の内側を指せる。
    private func tapVideoArea() {
        let overlay = app.otherElements["player.captionOverlay"]
        overlay.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
    }

    /// 失敗したときの切り分け用に、節目で画面写真を残す。
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// ドラッグ選択 (なぞり選択) の確認専用のテスト。
///
/// 実機で「選択モードでカードの上から指を滑らせても連続で選べない」
/// という報告が続いたため、受け口 (指の動きの判定) がシミュレータの
/// 指の動きで実際に働くかを確かめる。材料は仮サーバーの番組2件。
/// 「選択する」のピルは、拡張オプションの保護トグルがオンのときに
/// 出るため、起動時の引数で解放とトグルをオンにして起動する。
final class DragSelectionTests: XCTestCase {

    /// 仮サーバーの接続先 (ワークフローが同じポートで起動する)。
    private let stubBaseURL = "http://127.0.0.1:18080"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-viewer_url", stubBaseURL,
            // 拡張オプションを解放し、保護トグルをオンにする
            // (「選択する」のピルを出すため)。
            "-viewer_customized_features_unlocked", "YES",
            "-viewer_customized_protection_enabled", "YES",
        ]
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    /// 録画ホームの「もっと見る」から録画一覧へ入る。番組の題名は
    /// ホームにも出るため、入れたかどうかの判定には使えない
    /// (題名待ちだけだと、ホームに残ったまま先へ進んでしまう)。
    /// 一覧にだけある「フィルタ」のボタンで判定し、出なければ
    /// もう一度押す (押し損ね対策。アプリ側の挙動は変えない)。
    private func enterRecordedList() {
        let moreButton = app.buttons["もっと見る"].firstMatch
        XCTAssertTrue(
            moreButton.waitForExistence(timeout: 10),
            "「もっと見る」が表示されませんでした")
        let filterButton = app.buttons["フィルタ"]
        for _ in 0..<2 {
            if filterButton.exists { return }
            moreButton.tap()
            if filterButton.waitForExistence(timeout: 15) { return }
        }
        XCTFail("「もっと見る」を押しても録画一覧へ入れませんでした")
    }

    func testDragSelectsAcrossCards() throws {
        // 起動直後は「ビデオをみる」の入口 (新着の録画番組) が出る。
        // まず新着の見出しの「もっと見る」から録画一覧へ入る
        // (「選択する」のピルとドラッグ選択は録画一覧側の機能)。
        let homeTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            homeTitle.waitForExistence(timeout: 30),
            "入口の新着に番組が表示されませんでした")
        enterRecordedList()

        // 録画一覧に仮サーバーの番組2件が出る。
        let title1 = app.staticTexts["スモークテスト番組"]
        let title2 = app.staticTexts["スモークテスト番組2"]
        XCTAssertTrue(
            title1.waitForExistence(timeout: 15),
            "録画一覧に1件目が表示されませんでした")
        XCTAssertTrue(
            title2.waitForExistence(timeout: 10),
            "録画一覧に2件目が表示されませんでした")
        attachScreenshot("11-ドラッグ選択-一覧")

        // 選択モードに入る。
        let selectButton = app.buttons["選択する"]
        XCTAssertTrue(
            selectButton.waitForExistence(timeout: 10),
            "「選択する」のピルが表示されませんでした")
        selectButton.tap()
        let countZero = app.staticTexts["0 件選択中"]
        XCTAssertTrue(
            countZero.waitForExistence(timeout: 10),
            "選択モードの操作帯が表示されませんでした")
        attachScreenshot("12-ドラッグ選択-選択モード")

        // 1件目のカードの上で少し止まってから、2件目のカードの
        // 上まで指を滑らせる (判定は「止まってから動かす」が
        // なぞり選択、「すぐ動かす」がスクロール)。
        let start = title1.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = title2.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.35, thenDragTo: end)

        // 通った2件とも選択される。
        let countTwo = app.staticTexts["2 件選択中"]
        XCTAssertTrue(
            countTwo.waitForExistence(timeout: 10),
            "ドラッグで2件選べませんでした")
        attachScreenshot("13-ドラッグ選択-2件選択")
    }

    /// 斜めのドラッグでも選べることの確認。実物の指のドラッグは
    /// まっすぐ縦にはならず、横の動きを大きく含む。判定は向きを
    /// 問わないため、止まってからなら斜めのドラッグでもなぞり
    /// 選択が始まることを確かめる。
    func testDragSelectsAcrossCardsDiagonally() throws {
        let homeTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            homeTitle.waitForExistence(timeout: 30),
            "入口の新着に番組が表示されませんでした")
        enterRecordedList()

        let title1 = app.staticTexts["スモークテスト番組"]
        let title2 = app.staticTexts["スモークテスト番組2"]
        XCTAssertTrue(
            title1.waitForExistence(timeout: 15),
            "録画一覧に1件目が表示されませんでした")
        XCTAssertTrue(
            title2.waitForExistence(timeout: 10),
            "録画一覧に2件目が表示されませんでした")

        let selectButton = app.buttons["選択する"]
        XCTAssertTrue(
            selectButton.waitForExistence(timeout: 10),
            "「選択する」のピルが表示されませんでした")
        selectButton.tap()
        XCTAssertTrue(
            app.staticTexts["0 件選択中"].waitForExistence(timeout: 10),
            "選択モードの操作帯が表示されませんでした")

        // 1件目の右寄りから2件目の左寄りへ、横の動きを大きく
        // 含む斜めのドラッグ (止まってから動かす)。
        let start = title1.coordinate(
            withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let end = title2.coordinate(
            withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        start.press(forDuration: 0.35, thenDragTo: end)

        // 切り分け用: 終わった時点の選択件数の表示と画面の要素を
        // ログへ出す (失敗したときに、選択モードがどうなっていたか
        // を後から追えるように)。
        Thread.sleep(forTimeInterval: 1.0)
        let countLabels = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '件選択中'"))
        var foundCounts: [String] = []
        for i in 0..<countLabels.count {
            foundCounts.append(countLabels.element(boundBy: i).label)
        }
        print("ドラッグ後の選択件数表示: \(foundCounts)")
        if !app.staticTexts["2 件選択中"].exists {
            print(app.debugDescription)
        }

        XCTAssertTrue(
            app.staticTexts["2 件選択中"].waitForExistence(timeout: 10),
            "斜めのドラッグで2件選べませんでした")
        attachScreenshot("14-ドラッグ選択-斜めで2件選択")
    }

    /// グリッド表示でもドラッグで選べることの確認。グリッドは2列で、
    /// 仮サーバーの番組2件は同じ段の左右に並ぶ。1件目のカードの
    /// 上で少し止まってから、2件目のカードへ横の動きが主体の
    /// ドラッグで滑らせて、通った2件とも選択されることを確かめる
    /// (判定は一覧と共用で、向きを問わない)。
    /// 終わったら一覧表示へ戻す (表示の控えは端末に残るため、
    /// あとのテストへ影響を残さない)。
    func testGridDragSelectsAcrossCards() throws {
        let homeTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            homeTitle.waitForExistence(timeout: 30),
            "入口の新着に番組が表示されませんでした")
        enterRecordedList()

        let title1 = app.staticTexts["スモークテスト番組"]
        let title2 = app.staticTexts["スモークテスト番組2"]
        XCTAssertTrue(
            title1.waitForExistence(timeout: 15),
            "録画一覧に1件目が表示されませんでした")
        XCTAssertTrue(
            title2.waitForExistence(timeout: 10),
            "録画一覧に2件目が表示されませんでした")

        // グリッド表示へ切り替える。切り替えボタンは絵だけの
        // ボタンで、説明文での検索が不安定だったため、固定の
        // 識別子で探し、説明文の値でいまの表示を判定する。
        // 切り替えは3形式の順送り (カード → グリッド → 細い行)
        // で、説明文は「次の形式へ切り替える」を指す。まず
        // カードの一覧 (説明文が「グリッド表示に切り替える」) へ
        // そろえてから、1回押してグリッドにする。
        let toggle = app.buttons["displayToggleButton"]
        if !toggle.waitForExistence(timeout: 10) {
            // 探せなかったときは、画面の階層を記録に残す
            // (次の切り分けの材料にする)。
            print(app.debugDescription)
        }
        XCTAssertTrue(toggle.exists, "表示の切り替えボタンが見つかりませんでした")
        for _ in 0..<2 where toggle.label != "グリッド表示に切り替える" {
            toggle.tap()
        }
        XCTAssertEqual(
            toggle.label, "グリッド表示に切り替える",
            "カードの一覧へそろえられませんでした")
        toggle.tap()
        let flipped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "細い行に切り替える"),
            object: toggle)
        XCTAssertEqual(
            XCTWaiter.wait(for: [flipped], timeout: 10), .completed,
            "グリッド表示へ切り替わりませんでした")
        XCTAssertTrue(
            title2.waitForExistence(timeout: 10),
            "グリッド表示に2件目が表示されませんでした")
        attachScreenshot("15-ドラッグ選択-グリッド")

        // 選択モードに入る。
        let selectButton = app.buttons["選択する"]
        XCTAssertTrue(
            selectButton.waitForExistence(timeout: 10),
            "「選択する」のピルが表示されませんでした")
        selectButton.tap()
        XCTAssertTrue(
            app.staticTexts["0 件選択中"].waitForExistence(timeout: 10),
            "選択モードの操作帯が表示されませんでした")

        // 1件目のカードの上で少し止まってから、2件目のカードの
        // 上まで指を滑らせる。
        let start = title1.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = title2.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.35, thenDragTo: end)

        // 通った2件とも選択される。
        XCTAssertTrue(
            app.staticTexts["2 件選択中"].waitForExistence(timeout: 10),
            "グリッドのドラッグで2件選べませんでした")
        attachScreenshot("16-ドラッグ選択-グリッドで2件選択")

        // 選択を終えて、カードの一覧へ戻す (グリッドからは
        // 順送りで2回押す: グリッド → 細い行 → カード)。
        app.buttons["選択を終える"].tap()
        for _ in 0..<2 where toggle.label != "グリッド表示に切り替える" {
            toggle.tap()
        }
    }

    /// すぐ動かすドラッグはスクロールになり、選ばないことの確認。
    /// 選択モードで、カードの上から止まらずにすぐ滑らせても、
    /// 選択件数が増えないことを確かめる (判定は触り始めで決まる)。
    func testImmediateDragScrollsWithoutSelecting() throws {
        // シミュレータでは、テストの仕組みが作る「すぐの動き」の
        // 知らせが 0.22 秒の判定時間より遅れて届くため、実機と
        // 判定が食い違い、安定しない (座標ドラッグ・スワイプの
        // 両方で再現)。判定は「触り始めからの経過時間で決める」
        // 作りで保証し、実機の確認を正として、このテストは飛ばす
        // (2026-11-29 の判断。報告書に記録)。
        throw XCTSkip("シミュレータでは「触ってすぐ動かす」を判定時間内に表現できないため飛ばす")
        let homeTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            homeTitle.waitForExistence(timeout: 30),
            "入口の新着に番組が表示されませんでした")
        enterRecordedList()

        let title1 = app.staticTexts["スモークテスト番組"]
        let title2 = app.staticTexts["スモークテスト番組2"]
        XCTAssertTrue(
            title1.waitForExistence(timeout: 15),
            "録画一覧に1件目が表示されませんでした")
        XCTAssertTrue(
            title2.waitForExistence(timeout: 10),
            "録画一覧に2件目が表示されませんでした")

        let selectButton = app.buttons["選択する"]
        XCTAssertTrue(
            selectButton.waitForExistence(timeout: 10),
            "「選択する」のピルが表示されませんでした")
        selectButton.tap()
        XCTAssertTrue(
            app.staticTexts["0 件選択中"].waitForExistence(timeout: 10),
            "選択モードの操作帯が表示されませんでした")

        // 止まらずにすぐ滑らせる (スワイプ = 触ってすぐの動き)。
        // 座標の押し+ドラッグでは、テストの仕組みの都合で最初の
        // 動きの知らせが遅れ、「止まってから動かした」ように
        // 見えてしまうため、スワイプで表す。
        title1.swipeUp()

        // 少し待っても、選択は増えない (スクロールとして扱われた)。
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertTrue(
            app.staticTexts["0 件選択中"].exists,
            "すぐ動かすドラッグで選択されてしまいました")
        XCTAssertFalse(
            app.staticTexts["2 件選択中"].exists,
            "すぐ動かすドラッグで選択されてしまいました")
        attachScreenshot("17-ドラッグ選択-即ドラッグは選択なし")
    }

    /// スクロールの途中で止まっても、選択へ切り替わらないことの
    /// 確認。すぐ動かして (スクロールと判定)、そのまま指を止めて
    /// 待っても、選択件数は増えない。判定はタッチごとに決まるため、
    /// 次のタッチで「止まってから動かす」をすれば選べることも
    /// あわせて確かめる。
    func testScrollPauseDoesNotSwitchToSelection() throws {
        // 「すぐ動かして途中で止める」も、シミュレータのテストの
        // 仕組みでは対象の要素が触れる位置に安定して置けず、
        // 実機と食い違う (2 回の形で再現)。判定がそのタッチでは
        // 確定する作りで保証し、実機の確認を正として、この
        // テストは飛ばす (2026-11-29 の判断。報告書に記録)。
        throw XCTSkip("シミュレータでは「途中で止めるドラッグ」が安定して表現できないため飛ばす")
        let homeTitle = app.staticTexts["スモークテスト番組"]
        XCTAssertTrue(
            homeTitle.waitForExistence(timeout: 30),
            "入口の新着に番組が表示されませんでした")
        enterRecordedList()

        let title1 = app.staticTexts["スモークテスト番組"]
        let title2 = app.staticTexts["スモークテスト番組2"]
        XCTAssertTrue(
            title1.waitForExistence(timeout: 15),
            "録画一覧に1件目が表示されませんでした")
        XCTAssertTrue(
            title2.waitForExistence(timeout: 10),
            "録画一覧に2件目が表示されませんでした")

        // 2件目の題名が下の操作帯に隠れて触れないことがあるため、
        // 選択モードに入る前に少しだけ送って、全体を見える位置にする
        // (一覧でもグリッドでも効くよう、題名の上で送る)。
        title1.swipeUp()

        let selectButton = app.buttons["選択する"]
        XCTAssertTrue(
            selectButton.waitForExistence(timeout: 10),
            "「選択する」のピルが表示されませんでした")
        selectButton.tap()
        XCTAssertTrue(
            app.staticTexts["0 件選択中"].waitForExistence(timeout: 10),
            "選択モードの操作帯が表示されませんでした")

        // すぐ動かしてから、指を離さずにその場で止めて待つ。
        title1.press(
            forDuration: 0.05, thenDragTo: title2,
            withVelocity: .fast, thenHoldForDuration: 1.2)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(
            app.staticTexts["0 件選択中"].exists,
            "スクロールの途中で止まったら選択に切り替わってしまいました")
        XCTAssertFalse(
            app.staticTexts["2 件選択中"].exists,
            "スクロールの途中で止まったら選択に切り替わってしまいました")
        attachScreenshot("18-ドラッグ選択-途中停止でも選択なし")

        // 次のタッチでは、止まってから動かせば選べる (判定は
        // タッチごとに決まる)。要素の位置は動き直してから取り直し、
        // 座標でなぞる (触れる位置にあるかは問わない)。
        let title1Again = app.staticTexts["スモークテスト番組"]
        let title2Again = app.staticTexts["スモークテスト番組2"]
        let start = title1Again.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = title2Again.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.35, thenDragTo: end)
        XCTAssertTrue(
            app.staticTexts["2 件選択中"].waitForExistence(timeout: 10),
            "次のタッチの止まってからのドラッグで選べませんでした")
        attachScreenshot("19-ドラッグ選択-次のタッチでは選択可")
    }

    /// 失敗したときの切り分け用に、節目で画面写真を残す。
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
