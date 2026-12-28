#pragma once
#import <UIKit/UIKit.h>

// Layar Android di iPhone: video, sentuhan, keyboard, audio.
@interface IDPlayerController : UIViewController
// newDisplay: layar virtual terpisah. app: paket yang langsung dibuka, boleh nil.
- (instancetype)initWithNewDisplay:(BOOL)newDisplay app:(NSString *)package title:(NSString *)title;
@end

// Pilihan sesi, disimpan di NSUserDefaults.
@interface IDSession : NSObject
@property (class, nonatomic) NSInteger quality;          // 0 hemat, 1 seimbang, 2 tajam
@property (class, nonatomic) NSInteger fps;              // 30 / 60
@property (class, nonatomic) BOOL audio, screenOff, lockOnClose, appsOnNewDisplay;
@end
