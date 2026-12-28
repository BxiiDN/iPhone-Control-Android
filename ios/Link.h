#pragma once
#import <UIKit/UIKit.h>
#include "../core/scrcpy.h"

extern NSNotificationName const IDLinkChanged;     // status/info/aplikasi berubah
extern NSNotificationName const IDDevicesChanged;  // daftar device tersimpan atau hasil pencarian berubah

// Android yang pernah dipasangkan.
@interface IDDevice : NSObject
@property (nonatomic, copy) NSString *uid, *name, *serial, *android;
@property (nonatomic) NSInteger sdk, port;       // port = port terakhir yang berhasil
@property (nonatomic) BOOL remote;               // jaga adbd di port tetap 5555 (untuk Tailscale)
@property (nonatomic, strong) NSMutableArray<NSString *> *hosts;   // terbaru di depan
@property (nonatomic, strong) NSArray<NSString *> *pinned;         // paket di dock
@end

@interface IDStore : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<IDDevice *> *devices;
@property (nonatomic, strong) IDDevice *current;
- (void)add:(IDDevice *)d;     // menggabungkan bila serial atau alamatnya sudah dikenal
- (void)remove:(IDDevice *)d;
- (void)save;
@end

// Layanan ADB yang diiklankan Android di Wi-Fi ini.
@interface IDService : NSObject
@property (nonatomic, copy) NSString *name, *host;
@property (nonatomic) NSInteger port;
@property (nonatomic) BOOL pairing;
@end

@interface IDDiscovery : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) BOOL denied;  // izin Jaringan Lokal ditolak
- (void)start;
- (void)stop;
@property (nonatomic, readonly) NSArray<IDService *> *services;
- (IDService *)connectServiceForSerial:(NSString *)serial host:(NSString *)host;
@end

@interface IDApp : NSObject
@property (nonatomic, copy) NSString *package, *name;
@property (nonatomic) BOOL system, adaptive;
@property (nonatomic, strong) UIImage *rawIcon;
- (UIImage *)iconOfSize:(CGFloat)points;         // sudah dibentuk sesuai tema; disimpan di cache
@end

typedef NS_ENUM(NSInteger, IDLinkState) { IDLinkOffline, IDLinkConnecting, IDLinkApproval, IDLinkOnline };

// Koneksi hidup ke device aktif. Semua properti dibaca dari main thread.
@interface IDLink : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) IDLinkState state;
@property (nonatomic, readonly) NSString *error, *route;   // route: "Wi-Fi" / "Tailscale"
@property (nonatomic, readonly) BOOL needsPairing;
@property (nonatomic, readonly) NSInteger battery;
@property (nonatomic, readonly) BOOL charging, awake, locked, loadingApps;
@property (nonatomic, readonly) NSArray<IDApp *> *apps;
- (std::shared_ptr<idd::AdbConnection>)connection;
- (void)connect;
- (void)disconnect;
- (void)refresh;
- (void)reloadApps;
- (void)unlockWithPin:(NSString *)pin done:(void (^)(BOOL unlocked, NSString *error))done;
- (void)sleepScreen;
- (void)setRemote:(BOOL)on done:(void (^)(NSString *error))done;
@end

std::shared_ptr<idd::AdbKey> IDKey(void);                  // melempar idd::Error
const std::string &IDServerJar(void);
NSString *IDString(const std::string &s);
