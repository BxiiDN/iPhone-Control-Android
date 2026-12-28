#pragma once
#import <UIKit/UIKit.h>

extern NSNotificationName const IDThemeChanged;

typedef NS_ENUM(NSInteger, IDIconShape) { IDIconSquircle, IDIconCircle, IDIconTeardrop, IDIconSharp };

// Tema launcher. Setiap tema hanya tiga warna benih; versi terang/gelap diturunkan darinya.
@interface IDTheme : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<NSString *> *names;          // indeks 0 = ikut Android
@property (nonatomic) NSInteger index;
@property (nonatomic) NSInteger appearance;                          // 0 sistem, 1 terang, 2 gelap
@property (nonatomic) IDIconShape iconShape;
@property (nonatomic) NSInteger columns;                             // di lebar iPhone tegak
@property (nonatomic) BOOL showLabels, hideSystemApps;
@property (nonatomic, copy) NSArray<NSNumber *> *androidColors;      // ARGB dari wallpaper Android
@property (nonatomic, strong) UIImage *photo;                        // wallpaper pilihan pengguna, nil = gambar tema

- (NSArray<UIColor *> *)seedsAt:(NSInteger)index;
@property (nonatomic, readonly) UIColor *accent, *onAccent;          // dinamis terang/gelap
@property (nonatomic, readonly) UIColor *ink, *inkSoft;              // teks di atas wallpaper
@property (nonatomic, readonly) UIBlurEffect *glass;
- (void)applyTo:(UIWindow *)window;
- (UIBezierPath *)path:(IDIconShape)shape in:(CGRect)r;
- (UIBezierPath *)iconPathIn:(CGRect)r;                               // memakai bentuk yang dipilih
@end

// Wallpaper: langit, cakram, dan tiga pita bukit; atau foto pengguna.
@interface IDWallpaperView : UIView
@property (nonatomic) NSInteger previewIndex;                        // -1 = tema aktif
@end

UIButton *IDFilledButton(NSString *title, NSString *symbol);
UILabel *IDLabel(NSString *text, UIFontTextStyle style, UIFontWeight weight);
