#import "Link.h"
#import "Theme.h"
#include <arpa/inet.h>

using namespace idd;

NSNotificationName const IDLinkChanged = @"IDLinkChanged";
NSNotificationName const IDDevicesChanged = @"IDDevicesChanged";
static const int kFixedPort = 5555;

static NSString *const kDenied = @"iDeDroid belum diizinkan memakai Jaringan Lokal. Nyalakan di Pengaturan iPhone > Privasi & Keamanan > Jaringan Lokal.";
static void post(NSNotificationName n) { [NSNotificationCenter.defaultCenter postNotificationName:n object:nil]; }

NSString *IDString(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

static std::string bundled(NSString *name) {
    NSData *d = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:name ofType:@"jar"]];
    return std::string((const char *)d.bytes, d.length);
}
const std::string &IDServerJar(void) { static const std::string s = bundled(@"scrcpy-server"); return s; }

static NSString *supportDir(void) {
    NSString *d = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

std::shared_ptr<AdbKey> IDKey(void) {
    static std::mutex mu;
    static std::shared_ptr<AdbKey> key;
    std::lock_guard<std::mutex> l(mu);
    if (!key) {
        NSString *p = [supportDir() stringByAppendingPathComponent:@"adbkey"];
        key = AdbKey::loadOrCreate(p.fileSystemRepresentation);
        // Kunci ini setara akses penuh ke Android: jangan ikut backup iCloud, dan terenkripsi sebelum iPhone dibuka.
        NSURL *u = [NSURL fileURLWithPath:p];
        [u setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        [NSFileManager.defaultManager setAttributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication}
                                       ofItemAtPath:p error:nil];
    }
    return key;
}

// ---------------------------------------------------------------- Device tersimpan

@implementation IDDevice
- (instancetype)init {
    self = [super init];
    _uid = NSUUID.UUID.UUIDString;
    _name = @"Android";
    _serial = _android = @"";
    _hosts = [NSMutableArray new];
    return self;
}
- (NSDictionary *)plist {
    NSMutableDictionary *d = [@{@"uid": _uid, @"name": _name, @"serial": _serial, @"android": _android, @"sdk": @(_sdk),
                                @"port": @(_port), @"remote": @(_remote), @"hosts": [_hosts copy]} mutableCopy];
    if (_pinned) d[@"pinned"] = _pinned;
    return d;
}
- (instancetype)initWithPlist:(NSDictionary *)p {
    self = [self init];
    if (![p isKindOfClass:NSDictionary.class]) return nil;
    _uid = p[@"uid"] ?: _uid;
    _name = p[@"name"] ?: _name;
    _serial = p[@"serial"] ?: @"";
    _android = p[@"android"] ?: @"";
    _sdk = [p[@"sdk"] integerValue];
    _port = [p[@"port"] integerValue];
    _remote = [p[@"remote"] boolValue];
    _hosts = [p[@"hosts"] mutableCopy] ?: _hosts;
    _pinned = p[@"pinned"];
    return self;
}
@end

@implementation IDStore {
    NSMutableArray<IDDevice *> *_devices;
}
+ (instancetype)shared {
    static IDStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [IDStore new]; });
    return s;
}
- (instancetype)init {
    self = [super init];
    _devices = [NSMutableArray new];
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    for (id p in [u arrayForKey:@"devices"]) {
        IDDevice *d = [[IDDevice alloc] initWithPlist:p];
        if (d) [_devices addObject:d];
    }
    NSString *cur = [u stringForKey:@"current"];
    for (IDDevice *d in _devices) if ([d.uid isEqual:cur]) _current = d;
    if (!_current) _current = _devices.firstObject;
    return self;
}
- (NSArray *)devices { return _devices; }
- (void)setCurrent:(IDDevice *)d { _current = d; [self save]; }
- (void)add:(IDDevice *)d {
    for (IDDevice *e in _devices) {
        BOOL sameSerial = d.serial.length && [e.serial isEqual:d.serial];
        BOOL sameHost = !d.serial.length && d.hosts.count && [e.hosts containsObject:d.hosts[0]];
        if (!sameSerial && !sameHost) continue;
        for (NSString *h in d.hosts.reverseObjectEnumerator) { [e.hosts removeObject:h]; [e.hosts insertObject:h atIndex:0]; }
        if (d.port) e.port = d.port;
        self.current = e;
        return;
    }
    [_devices addObject:d];
    self.current = d;
}
- (void)remove:(IDDevice *)d {
    [_devices removeObject:d];
    if (_current == d) _current = _devices.firstObject;
    [self save];
}
- (void)save {
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    [u setObject:[_devices valueForKey:@"plist"] forKey:@"devices"];
    [u setObject:_current.uid forKey:@"current"];
    post(IDDevicesChanged);
}
@end

// ---------------------------------------------------------------- Pencarian Bonjour

@implementation IDService
@end

@interface IDDiscovery () <NSNetServiceBrowserDelegate, NSNetServiceDelegate>
@end

@implementation IDDiscovery {
    NSArray<NSNetServiceBrowser *> *_browsers;
    NSMutableArray<NSNetService *> *_found;
}
+ (instancetype)shared {
    static IDDiscovery *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [IDDiscovery new]; });
    return s;
}
- (void)start {
    if (_browsers) return;
    _denied = NO;
    _found = [NSMutableArray new];
    NSMutableArray *a = [NSMutableArray new];
    for (NSString *type in @[@"_adb-tls-connect._tcp.", @"_adb-tls-pairing._tcp."]) {
        NSNetServiceBrowser *b = [NSNetServiceBrowser new];
        b.delegate = self;
        [b searchForServicesOfType:type inDomain:@"local."];
        [a addObject:b];
    }
    _browsers = a;
}
- (void)stop {
    for (NSNetServiceBrowser *b in _browsers) { b.delegate = nil; [b stop]; }
    for (NSNetService *s in _found) { s.delegate = nil; [s stop]; }
    _browsers = nil;
    _found = nil;
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didNotSearch:(NSDictionary<NSString *, NSNumber *> *)e {
    [self stop];  // supaya start berikutnya (mis. setelah izin diberikan di Pengaturan) mencari lagi
    _denied = YES;
    post(IDDevicesChanged);
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didFindService:(NSNetService *)s moreComing:(BOOL)more {
    s.delegate = self;
    [_found addObject:s];
    [s resolveWithTimeout:10];
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)b didRemoveService:(NSNetService *)s moreComing:(BOOL)more {
    [_found removeObject:s];
    post(IDDevicesChanged);
}
- (void)netServiceDidResolveAddress:(NSNetService *)s { post(IDDevicesChanged); }
- (NSArray<IDService *> *)services {
    NSMutableArray *r = [NSMutableArray new];
    for (NSNetService *s in _found) {
        for (NSData *a in s.addresses) {
            auto *sa = (const sockaddr_in *)a.bytes;
            if (a.length < sizeof *sa || sa->sin_family != AF_INET) continue;
            char ip[INET_ADDRSTRLEN];
            inet_ntop(AF_INET, &sa->sin_addr, ip, sizeof ip);
            IDService *x = [IDService new];
            x.name = s.name;
            x.host = @(ip);
            x.port = s.port;
            x.pairing = [s.type containsString:@"pairing"];
            [r addObject:x];
            break;
        }
    }
    return r;
}
- (IDService *)connectServiceForSerial:(NSString *)serial host:(NSString *)host {
    IDService *byHost = nil;
    for (IDService *s in self.services) {
        if (s.pairing) continue;
        // Nama layanan: "adb-<serial>-<acak>"
        if (serial.length && [s.name hasPrefix:[NSString stringWithFormat:@"adb-%@-", serial]]) return s;
        if (host && [s.host isEqual:host]) byHost = s;
    }
    return byHost;
}
@end

// ---------------------------------------------------------------- Aplikasi & ikon

@implementation IDApp
- (UIImage *)iconOfSize:(CGFloat)pt {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        [NSNotificationCenter.defaultCenter addObserverForName:IDThemeChanged object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { [cache removeAllObjects]; }];
    });
    NSString *key = [NSString stringWithFormat:@"%@/%g/%d", _package, pt, _rawIcon != nil];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;
    CGRect r = CGRectMake(0, 0, pt, pt);
    IDTheme *t = IDTheme.shared;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:r.size] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[t iconPathIn:r] addClip];
        if (self.rawIcon && self.adaptive) {
            [self.rawIcon drawInRect:r];
        } else if (self.rawIcon) {
            [UIColor.whiteColor setFill];
            UIRectFill(r);
            CGFloat in = pt * (t.iconShape == IDIconCircle || t.iconShape == IDIconTeardrop ? 0.20 : 0.13);
            [self.rawIcon drawInRect:CGRectInset(r, in, in)];
        } else {
            // Ikon belum datang atau tidak ada: huruf depan di atas warna yang tetap untuk paket itu.
            unsigned h = 5381;
            for (const char *p = self.package.UTF8String; p && *p; p++) h = h * 33 + (unsigned char)*p;
            [[UIColor colorWithHue:(h % 360) / 360. saturation:0.45 brightness:0.62 alpha:1] setFill];
            UIRectFill(r);
            NSString *s = self.name.length ? [self.name substringWithRange:[self.name rangeOfComposedCharacterSequenceAtIndex:0]].uppercaseString : @"?";
            NSDictionary *a = @{NSFontAttributeName: [UIFont systemFontOfSize:pt * 0.46 weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: UIColor.whiteColor};
            CGSize z = [s sizeWithAttributes:a];
            [s drawAtPoint:CGPointMake((pt - z.width) / 2, (pt - z.height) / 2) withAttributes:a];
        }
    }];
    [cache setObject:img forKey:key];
    return img;
}
@end

// ---------------------------------------------------------------- Koneksi

namespace {
struct Race {
    std::mutex mu;
    std::condition_variable cv;
    std::shared_ptr<AdbConnection> winner;
    std::string host;
    int port = 0;
    size_t left = 0;
    std::vector<CancelFlag> flags;
    std::unique_ptr<Error> error;
};

int severity(Err e) {  // galat mana yang paling berguna untuk ditampilkan
    switch (e) {
        case Err::NotPaired: return 5;
        case Err::Rejected: return 4;
        case Err::Protocol: return 3;
        case Err::Timeout: return 2;
        case Err::Cancelled: return 0;
        default: return 1;
    }
}
}  // namespace

@implementation IDLink {
    std::shared_ptr<AdbConnection> _conn;
    dispatch_queue_t _work;     // perintah singkat, berurutan
    NSInteger _generation;      // naik setiap connect/disconnect; hasil lama diabaikan
    CancelFlag _cancel;
    NSTimer *_timer;
    int _tick;
    BOOL _wanted, _retryWhenSeen;
    NSString *_appsOwner;       // device pemilik _apps
}

+ (instancetype)shared {
    static IDLink *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [IDLink new]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    _apps = @[];
    _battery = -1;
    _work = dispatch_queue_create("idedroid.link", DISPATCH_QUEUE_SERIAL);
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(servicesChanged) name:IDDevicesChanged object:nil];
    __weak IDLink *w = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *t) { [w tick]; }];
    return self;
}

- (std::shared_ptr<AdbConnection>)connection { return _conn && _conn->alive() ? _conn : nullptr; }

- (void)tick {
    if (_state == IDLinkOnline && (!_conn || !_conn->alive())) {
        [self setState:IDLinkOffline error:@"Koneksi terputus"];
        if (_wanted) [self connect];
    } else if (_state == IDLinkOnline && ++_tick % 5 == 0) {
        [self refresh];
    } else if (_state == IDLinkOffline && _wanted && !_needsPairing && ++_tick % 5 == 0) {
        [self connect];  // Android baru menyala / iPhone baru masuk Wi-Fi
    }
}

- (void)servicesChanged {
    // Android baru saja muncul di jaringan: tidak perlu menunggu giliran percobaan berikutnya.
    IDDevice *d = IDStore.shared.current;
    BOOL seen = d && [IDDiscovery.shared connectServiceForSerial:d.serial host:d.hosts.firstObject];
    if (seen && _retryWhenSeen && _state == IDLinkOffline && _wanted && !_needsPairing) {
        _retryWhenSeen = NO;
        [self connect];
    }
}

- (void)setState:(IDLinkState)s error:(NSString *)e {
    _state = s;
    _error = e;
    if (s == IDLinkOffline) _retryWhenSeen = YES;
    post(IDLinkChanged);
}

- (void)closeCurrent {
    _generation++;
    if (_cancel) *_cancel = true;
    _cancel = nullptr;
    if (auto c = _conn) {
        _conn = nullptr;
        c->close();
        // Destruktor menunggu thread pembaca; jangan di main thread.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ (void)c; });
    }
}

- (void)disconnect {
    _wanted = NO;
    [self closeCurrent];
    [self setState:IDLinkOffline error:nil];
}

- (std::vector<std::pair<std::string, int>>)candidatesFor:(IDDevice *)d {
    std::vector<std::pair<std::string, int>> r;
    auto add = [&](NSString *h, NSInteger p) {
        std::pair<std::string, int> x(h.UTF8String, (int)p);
        if (h.length && p > 0 && std::find(r.begin(), r.end(), x) == r.end()) r.push_back(x);
    };
    if (IDService *s = [IDDiscovery.shared connectServiceForSerial:d.serial host:d.hosts.firstObject]) add(s.host, s.port);
    for (NSString *h in d.hosts) {
        add(h, d.port);
        if (d.remote) add(h, kFixedPort);
    }
    return r;
}

- (void)connect {
    IDDevice *d = IDStore.shared.current;
    [self closeCurrent];
    if (![_appsOwner isEqual:d.uid]) {  // ganti device: jangan tampilkan aplikasi dan status device sebelumnya
        _appsOwner = d.uid;
        _apps = @[];
        _battery = -1;
        _awake = _locked = NO;
    }
    if (!d) return [self setState:IDLinkOffline error:nil];
    _wanted = YES;
    _needsPairing = NO;
    auto list = [self candidatesFor:d];
    if (list.empty()) return [self setState:IDLinkOffline error:IDDiscovery.shared.denied ? kDenied : @"Android belum terlihat di jaringan ini"];
    [self setState:IDLinkConnecting error:nil];
    NSInteger gen = _generation;
    auto cancel = std::make_shared<std::atomic<bool>>(false);
    _cancel = cancel;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        auto race = std::make_shared<Race>();
        std::shared_ptr<AdbKey> key;
        try {
            key = IDKey();
        } catch (Error &e) {
            NSString *m = IDString(e.what());
            dispatch_async(dispatch_get_main_queue(), ^{ if (gen == self->_generation) [self setState:IDLinkOffline error:m]; });
            return;
        }
        race->left = list.size();
        for (size_t i = 0; i < list.size(); i++) race->flags.push_back(std::make_shared<std::atomic<bool>>(false));
        // Coba semua alamat sekaligus (Wi-Fi rumah dan Tailscale); yang pertama tersambung dipakai.
        for (size_t i = 0; i < list.size(); i++) {
            std::thread([=] {
                try {
                    AdbConnection::Options o;
                    o.cancel = race->flags[i];
                    o.onNeedsApproval = [=] {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (gen == self->_generation) [self setState:IDLinkApproval error:nil];
                        });
                    };
                    auto c = AdbConnection::connect(list[i].first, list[i].second, key, o);
                    std::lock_guard<std::mutex> l(race->mu);
                    if (!race->winner) {
                        race->winner = c;
                        race->host = list[i].first;
                        race->port = list[i].second;
                        for (size_t j = 0; j < race->flags.size(); j++) if (j != i) *race->flags[j] = true;
                    }
                } catch (Error &e) {
                    std::lock_guard<std::mutex> l(race->mu);
                    if (!race->error || severity(e.kind) > severity(race->error->kind)) race->error.reset(new Error(e));
                }
                std::lock_guard<std::mutex> l(race->mu);
                race->left--;
                race->cv.notify_all();
            }).detach();
        }
        std::unique_lock<std::mutex> l(race->mu);
        while (!race->winner && race->left) {
            race->cv.wait_for(l, std::chrono::milliseconds(150));
            if (*cancel && !race->winner) for (auto &f : race->flags) *f = true;
        }
        auto conn = race->winner;
        NSString *host = IDString(race->host), *err = race->error ? IDString(race->error->what()) : nil;
        int port = race->port;
        BOOL unpaired = !conn && race->error && race->error->kind == Err::NotPaired;
        l.unlock();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen != self->_generation) { if (conn) conn->close(); return; }
            if (!conn) {
                self->_needsPairing = unpaired;
                return [self setState:IDLinkOffline error:IDDiscovery.shared.denied && !unpaired ? kDenied : err];
            }
            self->_conn = conn;
            self->_route = isTailscaleIp(host.UTF8String) ? @"Tailscale" : @"Wi-Fi";
            [d.hosts removeObject:host];
            [d.hosts insertObject:host atIndex:0];
            if (port != kFixedPort || !d.remote) d.port = port;
            [IDStore.shared save];
            [self setState:IDLinkOnline error:nil];
            [self refresh];
            [self reloadApps];
            if (d.remote && port != kFixedPort) [self setRemote:YES done:nil];
        });
    });
}

- (void)refresh {
    auto c = self.connection;
    IDDevice *d = IDStore.shared.current;
    NSInteger gen = _generation;
    if (!c) return;
    dispatch_async(_work, ^{
        DeviceInfo i;
        try { i = queryDevice(*c); } catch (Error &) { return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen != self->_generation) return;
            NSString *serial = IDString(i.serial);
            if (d.serial.length && serial.length && ![d.serial isEqual:serial]) {
                // Router memberi alamat ini ke Android lain. Jangan kendalikan device yang salah.
                if (d.hosts.count) [d.hosts removeObjectAtIndex:0];
                [IDStore.shared save];
                if (d.hosts.count) return [self connect];
                [self closeCurrent];
                return [self setState:IDLinkOffline error:@"Alamat ini sekarang dipakai Android lain. Pasangkan ulang."];
            }
            self->_battery = i.battery;
            self->_charging = i.charging;
            self->_awake = i.awake;
            self->_locked = i.locked;
            BOOL changed = NO;
            if (!i.model.empty() && [d.name isEqual:@"Android"]) { d.name = IDString(i.model); changed = YES; }
            if (serial.length && ![d.serial isEqual:serial]) { d.serial = serial; changed = YES; }
            if (d.sdk != i.sdk) { d.sdk = i.sdk; d.android = IDString(i.androidVersion); changed = YES; }
            NSMutableArray *now = [NSMutableArray new];
            for (auto &a : i.addresses) [now addObject:IDString(a.second)];
            for (NSString *ip in now) if (![d.hosts containsObject:ip]) { [d.hosts addObject:ip]; changed = YES; }
            // Buang alamat usang, tetapi bukan yang masih dimiliki Android (termasuk Tailscale) atau yang sedang dipakai.
            for (NSInteger k = d.hosts.count - 1; k > 0 && d.hosts.count > 6; k--)
                if (![now containsObject:d.hosts[k]]) { [d.hosts removeObjectAtIndex:k]; changed = YES; }
            if (changed) [IDStore.shared save];
            post(IDLinkChanged);
        });
    });
}

- (NSString *)iconDirFor:(IDDevice *)d {
    NSString *p = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:[@"icons-" stringByAppendingString:d.uid]];
    [NSFileManager.defaultManager createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:nil];
    return p;
}

- (void)reloadApps {
    auto c = self.connection;
    IDDevice *d = IDStore.shared.current;
    if (!c || _loadingApps) return;
    _loadingApps = YES;
    post(IDLinkChanged);
    NSInteger gen = _generation;
    NSString *dir = [self iconDirFor:d];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        try {
            LauncherClient lc(c, bundled(@"helper"));
            LauncherInfo info = lc.load();
            NSMutableArray<IDApp *> *apps = [NSMutableArray new];
            NSMutableArray *colors = [NSMutableArray new];
            for (uint32_t x : info.colors) [colors addObject:@(x)];
            std::vector<std::string> missing;
            auto wanted = std::make_shared<std::map<std::string, std::pair<IDApp *, NSString *>>>();
            for (auto &a : info.apps) {
                IDApp *x = [IDApp new];
                x.package = IDString(a.package);
                x.name = IDString(a.name);
                x.system = a.system;
                NSString *file = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%lld", x.package, (long long)a.updated]];
                // Berkas cache: 1 byte adaptif + PNG.
                NSData *f = [NSData dataWithContentsOfFile:file];
                if (f.length > 1) {
                    x.adaptive = *(const char *)f.bytes;
                    x.rawIcon = [UIImage imageWithData:[f subdataWithRange:NSMakeRange(1, f.length - 1)]];
                } else {
                    missing.push_back(a.package);
                    (*wanted)[a.package] = {x, file};
                }
                [apps addObject:x];
            }
            [apps sortUsingComparator:^NSComparisonResult(IDApp *a, IDApp *b) { return [a.name localizedCaseInsensitiveCompare:b.name]; }];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen != self->_generation) return;
                self->_apps = apps;
                IDTheme.shared.androidColors = colors;
                post(IDLinkChanged);
            });
            int n = 0;
            lc.icons(missing, [&](const std::string &pkg, bool adaptive, const std::string &png) {
                auto it = wanted->find(pkg);
                if (it == wanted->end() || png.empty()) return;
                NSMutableData *f = [NSMutableData dataWithBytes:&adaptive length:1];
                [f appendBytes:png.data() length:png.size()];
                [f writeToFile:it->second.second atomically:YES];
                UIImage *img = [UIImage imageWithData:[NSData dataWithBytes:png.data() length:png.size()]];
                IDApp *x = it->second.first;
                // Salinan lokal: blok di dalam lambda [&] hanya menyimpan referensi, yang sudah mati saat blok berjalan.
                IDLink *link = self;
                NSInteger g = gen;
                BOOL show = ++n % 8 == 0;  // perbarui grid per beberapa ikon, bukan setiap ikon
                dispatch_async(dispatch_get_main_queue(), ^{
                    x.adaptive = adaptive;
                    x.rawIcon = img;
                    if (show && g == link->_generation) post(IDLinkChanged);
                });
            });
        } catch (Error &e) {
            NSLog(@"launcher: %s", e.what());
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_loadingApps = NO;
            post(IDLinkChanged);
            if (gen != self->_generation && self->_state == IDLinkOnline) [self reloadApps];
        });
    });
}

- (void)unlockWithPin:(NSString *)pin done:(void (^)(BOOL, NSString *))done {
    auto c = self.connection;
    if (!c) return done(NO, @"Android tidak terhubung");
    std::string p = pin.UTF8String ?: "";
    dispatch_async(_work, ^{
        BOOL ok = NO;
        NSString *err = nil;
        try { ok = wakeAndUnlock(*c, p); } catch (Error &e) { err = IDString(e.what()); }
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok, err); [self refresh]; });
    });
}

- (void)sleepScreen {
    auto c = self.connection;
    if (!c) return;
    dispatch_async(_work, ^{
        try { c->shell("input keyevent 223"); } catch (Error &) {}
        dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
    });
}

- (void)setRemote:(BOOL)on done:(void (^)(NSString *))done {
    IDDevice *d = IDStore.shared.current;
    auto c = self.connection;
    NSInteger gen = _generation;
    if (!c || !d) { if (done) done(@"Hubungkan Android lebih dulu"); return; }
    dispatch_async(_work, ^{
        NSString *err = nil;
        BOOL restarted = YES;
        try {
            // Catat semua alamat (termasuk Tailscale) sebelum adbd dimulai ulang.
            DeviceInfo i = queryDevice(*c);
            dispatch_sync(dispatch_get_main_queue(), ^{
                for (auto &a : i.addresses) if (![d.hosts containsObject:IDString(a.second)]) [d.hosts addObject:IDString(a.second)];
            });
            // Sudah aktif? Jangan mulai ulang adbd lagi: koneksi akan putus-sambung tanpa henti.
            bool active = atoi(c->shell("getprop service.adb.tcp.port").c_str()) == kFixedPort;
            if (on == active) restarted = NO;
            else if (on) enableFixedPort(*c, kFixedPort);
            else c->open("usb:")->readAll(5000);
        } catch (Error &e) {
            if (e.kind != Err::Closed) err = IDString(e.what());
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (!err) {
                d.remote = on;
                [IDStore.shared save];
                if (restarted && gen == self->_generation) [self connect];
            }
            if (done) done(err);
        });
    });
}
@end
