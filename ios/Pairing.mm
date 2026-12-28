#import "Pairing.h"
#import "Link.h"
#import "Theme.h"
#import <CoreImage/CoreImage.h>

using namespace idd;

@interface IDPairingController () <UITextFieldDelegate>
@end

@implementation IDPairingController {
    UISegmentedControl *_mode;
    UIStackView *_body;
    UITextField *_code, *_addr, *_host, *_port;
    UILabel *_state;
    UIActivityIndicatorView *_spin;
    UIScrollView *_scroll;
    NSString *_qrName, *_qrPass;
    BOOL _busy, _done;
    int _waits;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hubungkan Android";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(dismissSelf)];
    self.navigationItem.leftBarButtonItem.accessibilityLabel = @"Tutup";

    // Sandi sekali pakai untuk QR; hanya huruf/angka karena ';' dan ':' punya arti di format QR Wi-Fi.
    static const char abc[] = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
    NSMutableString *r = [NSMutableString new];
    for (int i = 0; i < 20; i++) [r appendFormat:@"%c", abc[arc4random_uniform(sizeof abc - 1)]];
    _qrName = [@"idedroid-" stringByAppendingString:[r substringToIndex:8]];
    _qrPass = [r substringFromIndex:8];

    _scroll = [UIScrollView new];
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_scroll];
    _mode = [[UISegmentedControl alloc] initWithItems:@[@"Pindai QR", @"Kode", @"Alamat IP"]];
    _mode.selectedSegmentIndex = MAX(0, MIN(2, [NSUserDefaults.standardUserDefaults integerForKey:@"pairTab"]));  // hanya diisi uji simulator
    [_mode addTarget:self action:@selector(modeChanged) forControlEvents:UIControlEventValueChanged];
    _body = [UIStackView new];
    _body.axis = UILayoutConstraintAxisVertical;
    _body.spacing = 16;
    _state = IDLabel(@"", UIFontTextStyleCallout, UIFontWeightMedium);
    _state.textAlignment = NSTextAlignmentCenter;
    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    UIStackView *root = [[UIStackView alloc] initWithArrangedSubviews:@[_mode, _body, _spin, _state]];
    root.axis = UILayoutConstraintAxisVertical;
    root.spacing = 20;
    root.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:root];
    NSLayoutConstraint *w = [root.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor constant:-40];
    w.priority = 999;  // di atas daya tahan teks (750), kalau tidak kolomnya menyusut mengikuti teks
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor], [_scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [root.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:16],
        [root.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [root.centerXAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.centerXAnchor],
        [root.widthAnchor constraintLessThanOrEqualToConstant:460], w,
    ]];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(servicesChanged) name:IDDevicesChanged object:nil];
    [nc addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [IDDiscovery.shared start];
    [self modeChanged];
}

- (void)keyboard:(NSNotification *)n {
    CGRect f = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat h = MAX(0, CGRectGetMaxY(self.view.bounds) - f.origin.y - self.view.safeAreaInsets.bottom);
    _scroll.contentInset = UIEdgeInsetsMake(0, 0, h, 0);
}

- (void)dismissSelf { _done = YES; [self dismissViewControllerAnimated:YES completion:nil]; }

// ---- Isi tiap tab

- (UIView *)steps:(NSArray<NSString *> *)texts {
    UIStackView *s = [UIStackView new];
    s.axis = UILayoutConstraintAxisVertical;
    s.spacing = 12;
    [texts enumerateObjectsUsingBlock:^(NSString *t, NSUInteger i, BOOL *stop) {
        UILabel *n = IDLabel([NSString stringWithFormat:@"%lu", (unsigned long)i + 1], UIFontTextStyleSubheadline, UIFontWeightBold);
        n.textColor = IDTheme.shared.onAccent;
        n.backgroundColor = IDTheme.shared.accent;
        n.textAlignment = NSTextAlignmentCenter;
        n.layer.cornerRadius = 13;
        n.clipsToBounds = YES;
        [n.widthAnchor constraintEqualToConstant:26].active = YES;
        [n.heightAnchor constraintEqualToConstant:26].active = YES;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[n, IDLabel(t, UIFontTextStyleCallout, UIFontWeightRegular)]];
        row.spacing = 12;
        row.alignment = UIStackViewAlignmentTop;
        [s addArrangedSubview:row];
    }];
    return s;
}

- (UITextField *)field:(NSString *)placeholder keyboard:(UIKeyboardType)k {
    UITextField *f = [UITextField new];
    f.placeholder = placeholder;
    f.keyboardType = k;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.backgroundColor = UIColor.secondarySystemBackgroundColor;
    f.layer.cornerRadius = 12;
    f.layer.cornerCurve = kCACornerCurveContinuous;
    f.font = [UIFont systemFontOfSize:17];
    f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 1)];
    f.leftViewMode = UITextFieldViewModeAlways;
    f.delegate = self;
    [f.heightAnchor constraintEqualToConstant:50].active = YES;
    return f;
}

- (UIImage *)qrImage {
    NSString *text = [NSString stringWithFormat:@"WIFI:T:ADB;S:%@;P:%@;;", _qrName, _qrPass];
    CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[text dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [f setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *o = [f.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(12, 12)];
    CGImageRef c = [[CIContext context] createCGImage:o fromRect:o.extent];
    UIImage *img = [UIImage imageWithCGImage:c];
    CGImageRelease(c);
    return img;
}

- (void)modeChanged {
    for (UIView *v in _body.arrangedSubviews) [v removeFromSuperview];
    if (!_busy) [self say:nil busy:NO];
    NSString *dev = @"Di Android, buka Setelan > Tentang ponsel, ketuk Nomor build 7 kali. Lalu buka Opsi pengembang > Wireless debugging dan nyalakan.";
    switch (_mode.selectedSegmentIndex) {
        case 0: {
            UIImageView *q = [[UIImageView alloc] initWithImage:[self qrImage]];
            q.contentMode = UIViewContentModeScaleAspectFit;
            q.layer.magnificationFilter = kCAFilterNearest;
            q.backgroundColor = UIColor.whiteColor;
            q.layer.cornerRadius = 20;
            q.clipsToBounds = YES;
            q.isAccessibilityElement = YES;
            q.accessibilityLabel = @"Kode QR pairing";
            q.translatesAutoresizingMaskIntoConstraints = NO;
            UIView *box = [UIView new];
            [box addSubview:q];
            [NSLayoutConstraint activateConstraints:@[
                [q.widthAnchor constraintEqualToConstant:232], [q.heightAnchor constraintEqualToConstant:232],
                [q.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
                [q.topAnchor constraintEqualToAnchor:box.topAnchor], [q.bottomAnchor constraintEqualToAnchor:box.bottomAnchor]]];
            [_body addArrangedSubview:box];
            [_body addArrangedSubview:[self steps:@[
                dev, @"Ketuk \"Pasangkan perangkat dengan kode QR\", lalu arahkan kamera Android ke kode ini.",
                @"iPhone dan Android harus berada di Wi-Fi yang sama saat memasangkan. Butuh Android 11 atau lebih baru."]]];
            if (!_busy) [self say:@"Menunggu Android memindai…" busy:YES];
            break;
        }
        case 1: {
            [_body addArrangedSubview:[self steps:@[dev, @"Ketuk \"Pasangkan perangkat dengan kode pasangan\". Biarkan jendelanya terbuka.",
                                                    @"Masukkan kode 6 angka yang tampil di Android."]]];
            _code = [self field:@"Kode 6 angka" keyboard:UIKeyboardTypeNumberPad];
            _code.font = [UIFont monospacedDigitSystemFontOfSize:26 weight:UIFontWeightSemibold];
            [_code addTarget:self action:@selector(codeChanged) forControlEvents:UIControlEventEditingChanged];
            _addr = [self field:@"Alamat IP & port, mis. 192.168.1.7:37123" keyboard:UIKeyboardTypeNumbersAndPunctuation];
            UIButton *go = IDFilledButton(@"Pasangkan", nil);
            [go addTarget:self action:@selector(pairWithCode) forControlEvents:UIControlEventTouchUpInside];
            for (UIView *v in @[_code, _addr, go]) [_body addArrangedSubview:v];
            [self servicesChanged];
            break;
        }
        default: {
            [_body addArrangedSubview:IDLabel(@"Untuk Android yang sudah pernah dipasangkan, misalnya lewat alamat Tailscale (100.x.x.x), atau Android 10 ke bawah yang port 5555-nya sudah dibuka.",
                                              UIFontTextStyleCallout, UIFontWeightRegular)];
            _host = [self field:@"Alamat IP atau nama Tailscale" keyboard:UIKeyboardTypeURL];
            _port = [self field:@"Port (biasanya 5555)" keyboard:UIKeyboardTypeNumberPad];
            UIButton *go = IDFilledButton(@"Hubungkan", nil);
            [go addTarget:self action:@selector(connectDirect) forControlEvents:UIControlEventTouchUpInside];
            for (UIView *v in @[_host, _port, go]) [_body addArrangedSubview:v];
        }
    }
}

- (void)say:(NSString *)t busy:(BOOL)b {
    _state.text = t;
    _state.textColor = b ? UIColor.secondaryLabelColor : UIColor.systemRedColor;
    b ? [_spin startAnimating] : [_spin stopAnimating];
}

- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }

// ---- Proses

- (void)servicesChanged {
    if (_busy || _done) return;
    if (IDDiscovery.shared.denied) [self say:@"iDeDroid belum diizinkan memakai Jaringan Lokal. Nyalakan di Pengaturan iPhone > Privasi & Keamanan > Jaringan Lokal." busy:NO];
    for (IDService *s in IDDiscovery.shared.services) {
        if (!s.pairing) continue;
        if ([s.name isEqual:_qrName]) return [self pairHost:s.host port:s.port code:_qrPass];
        if (_mode.selectedSegmentIndex == 1 && !_addr.text.length)
            _addr.text = [NSString stringWithFormat:@"%@:%ld", s.host, (long)s.port];
    }
}

- (void)codeChanged {
    if (_code.text.length > 6) _code.text = [_code.text substringToIndex:6];
    if (_code.text.length == 6 && _addr.text.length) [self pairWithCode];
}

- (void)pairWithCode {
    if (_busy) return;
    NSArray *a = [_addr.text componentsSeparatedByString:@":"];
    if (_code.text.length != 6) return [self say:@"Kodenya 6 angka" busy:NO];
    if (a.count != 2 || [a[1] integerValue] <= 0) return [self say:@"Isi alamat IP & port yang tampil di bawah kode, mis. 192.168.1.7:37123" busy:NO];
    [self.view endEditing:YES];
    [self pairHost:a[0] port:[a[1] integerValue] code:_code.text];
}

- (void)pairHost:(NSString *)host port:(NSInteger)port code:(NSString *)code {
    _busy = YES;
    [self say:@"Memasangkan…" busy:YES];
    std::string h = host.UTF8String, c = code.UTF8String;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        try { pair(h, (int)port, c, *IDKey()); } catch (Error &e) { err = IDString(e.what()); }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_done) return;
            if (err) {
                self->_busy = NO;
                if (self->_mode.selectedSegmentIndex == 1) { self->_code.text = @""; self->_addr.text = @""; }
                return [self say:err busy:NO];
            }
            [self say:@"Berhasil dipasangkan. Mencari koneksinya…" busy:YES];
            self->_waits = 0;
            [self findConnectPort:host];
        });
    });
}

// Port koneksi berbeda dari port pairing; Android mengiklankannya lewat Bonjour.
- (void)findConnectPort:(NSString *)host {
    if (_done) return;
    IDService *s = [IDDiscovery.shared connectServiceForSerial:nil host:host];
    if (s) {
        IDDevice *d = [IDDevice new];
        NSRange a = [s.name rangeOfString:@"-"], b = [s.name rangeOfString:@"-" options:NSBackwardsSearch];
        if ([s.name hasPrefix:@"adb-"] && b.location > a.location)
            d.serial = [s.name substringWithRange:NSMakeRange(a.location + 1, b.location - a.location - 1)];
        [d.hosts addObject:host];
        d.port = s.port;
        return [self finishWith:d];
    }
    if (++_waits > 24) {
        _busy = NO;
        _mode.selectedSegmentIndex = 2;
        [self modeChanged];
        _host.text = host;
        [_port becomeFirstResponder];
        return [self say:@"Sudah dipasangkan. Isi port yang tampil di halaman utama Wireless debugging (\"Alamat IP & Port\")." busy:NO];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self findConnectPort:host]; });
}

- (void)connectDirect {
    if (_busy) return;
    NSString *h = [_host.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSInteger p = _port.text.length ? _port.text.integerValue : 5555;
    if (!h.length) return [self say:@"Isi alamat IP Android" busy:NO];
    if (p < 1 || p > 65535) return [self say:@"Port harus antara 1 dan 65535" busy:NO];
    IDDevice *d = [IDDevice new];
    [d.hosts addObject:h];
    d.port = p;
    d.remote = p == 5555;
    [self finishWith:d];
}

- (void)finishWith:(IDDevice *)d {
    [IDStore.shared add:d];
    [self dismissSelf];
    [IDLink.shared connect];
}
@end
