#import <Foundation/Foundation.h>

@class VLCMediaPlayer;

NS_ASSUME_NONNULL_BEGIN

/// VLCKit のスナップショット取得を、Swift へ NSException を
/// 伝播させずに失敗として返せるよう包んだもの。
@interface NativeVideoSnapshot : NSObject

/// 再生中の映像フレームを、指定したパスへ PNG で保存する。
/// 幅・高さ 0 は映像本来の解像度を保つ指定。画面の写しではないため、
/// 操作表示や字幕・コメントの重ね物は入らない。
+ (BOOL)savePlayer:(VLCMediaPlayer *)player toPath:(NSString *)path NS_SWIFT_NAME(save(player:path:));

@end

NS_ASSUME_NONNULL_END
