#import "Player.h"
#import "Link.h"
#import "Theme.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#include "../core/h264.h"
#include "../core/pcm_ring.h"

using namespace idd;

@implementation IDSession
static NSUserDefaults *ud(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"quality": @1, @"fps": @60, @"audio": @YES, @"newDisplay": @YES}];
    });
    return NSUserDefaults.standardUserDefaults;
}
+ (NSInteger)quality { return MAX(0, MIN(2, [ud() integerForKey:@"quality"])); }
+ (void)setQuality:(NSInteger)v { [ud() setInteger:v forKey:@"quality"]; }
+ (NSInteger)fps { return [ud() integerForKey:@"fps"]; }
+ (void)setFps:(NSInteger)v { [ud() setInteger:v forKey:@"fps"]; }
+ (BOOL)audio { return [ud() boolForKey:@"audio"]; }
+ (void)setAudio:(BOOL)v { [ud() setBool:v forKey:@"audio"]; }
+ (BOOL)screenOff { return [ud() boolForKey:@"screenOff"]; }
+ (void)setScreenOff:(BOOL)v { [ud() setBool:v forKey:@"screenOff"]; }
+ (BOOL)lockOnClose { return [ud() boolForKey:@"lockOnClose"]; }
+ (void)setLockOnClose:(BOOL)v { [ud() setBool:v forKey:@"lockOnClose"]; }
+ (BOOL)appsOnNewDisplay { return [ud() boolForKey:@"newDisplay"]; }
+ (void)setAppsOnNewDisplay:(BOOL)v { [ud() setBool:v forKey:@"newDisplay"]; }
@end

// ---------------------------------------------------------------- Audio

class AudioOut {
public:
    PcmRing ring;
    void start() {
        AVAudioSession *s = AVAudioSession.sharedInstance;
        [s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        [s setPreferredIOBufferDuration:0.01 error:nil];
        [s setActive:YES error:nil];
        AudioComponentDescription d = {kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0};
        AudioComponent comp = AudioComponentFindNext(NULL, &d);
        if (!comp || AudioComponentInstanceNew(comp, &unit_)) { unit_ = NULL; return; }
        AudioStreamBasicDescription f = {48000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16, 0};
        AURenderCallbackStruct cb = {render, this};
        AudioUnitSetProperty(unit_, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, sizeof f);
        AudioUnitSetProperty(unit_, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb);
        if (AudioUnitInitialize(unit_) == noErr) AudioOutputUnitStart(unit_);
        // Telepon atau alarm menghentikan unit audio; nyalakan lagi begitu selesai.
        AudioUnit u = unit_;
        auto gate = gate_;
        observer_ = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionInterruptionNotification object:nil
                                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            if ([n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeEnded) return;
            std::lock_guard<std::mutex> l(gate->mu);
            if (gate->closed) return;
            [AVAudioSession.sharedInstance setActive:YES error:nil];
            AudioOutputUnitStart(u);
        }];
    }
    ~AudioOut() {
        if (!unit_) return;
        if (observer_) [NSNotificationCenter.defaultCenter removeObserver:observer_];
        std::lock_guard<std::mutex> l(gate_->mu);
        gate_->closed = true;
        AudioOutputUnitStop(unit_);
        AudioUnitUninitialize(unit_);
        AudioComponentInstanceDispose(unit_);
    }
private:
    static OSStatus render(void *self, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32 frames, AudioBufferList *io) {
        ((AudioOut *)self)->ring.read((int16_t *)io->mBuffers[0].mData, frames);
        return noErr;
    }
    struct Gate { std::mutex mu; bool closed = false; };  // blok notifikasi bisa masih berjalan di main thread
    std::shared_ptr<Gate> gate_ = std::make_shared<Gate>();
    id observer_ = nil;
    AudioUnit unit_ = NULL;
};

// ---------------------------------------------------------------- Video

class VideoOut {
public:
    explicit VideoOut(AVSampleBufferDisplayLayer *l) : layer_(l) {}
    ~VideoOut() { if (fmt_) CFRelease(fmt_); }
    std::function<void()> needKeyframe;

    // Dipanggil hanya dari thread video.
    void feed(const uint8_t *data, size_t n, bool config, bool key) {
        auto nals = splitAnnexB(data, n);
        if (config) {
            const uint8_t *ptr[2] = {};
            size_t len[2] = {};
            for (auto &x : nals) {
                int t = x.second ? x.first[0] & 31 : 0;
                if (t == 7 || t == 8) { ptr[t - 7] = x.first; len[t - 7] = x.second; }
            }
            CMVideoFormatDescriptionRef f = NULL;
            if (ptr[0] && ptr[1] && !CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, 2, ptr, len, 4, &f)) {
                if (fmt_) CFRelease(fmt_);
                fmt_ = f;
                waitKey_ = true;
            }
            return;
        }
        if (!fmt_) return;
        if (layer_.status == AVQueuedSampleBufferRenderingStatusFailed || layer_.requiresFlushToResumeDecoding) {
            // Terjadi setelah app kembali dari latar belakang: decoder perlu dimulai dari keyframe.
            [layer_ flush];
            if (!waitKey_ && needKeyframe) needKeyframe();
            waitKey_ = true;
        }
        if (waitKey_ && !key) return;
        waitKey_ = false;
        std::vector<uint8_t> avcc = toAvcc(nals);
        if (avcc.empty()) return;
        CMBlockBufferRef bb = NULL;
        CMSampleBufferRef sb = NULL;
        size_t size = avcc.size();
        if (!CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &bb) &&
            !CMBlockBufferReplaceDataBytes(avcc.data(), bb, 0, size) &&
            !CMSampleBufferCreateReady(NULL, bb, fmt_, 1, 0, NULL, 1, &size, &sb)) {
            CFArrayRef a = CMSampleBufferGetSampleAttachmentsArray(sb, true);
            CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(a, 0), kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
            [layer_ enqueueSampleBuffer:sb];
        }
        if (sb) CFRelease(sb);
        if (bb) CFRelease(bb);
    }
private:
    AVSampleBufferDisplayLayer *layer_;
    CMVideoFormatDescriptionRef fmt_ = NULL;
    bool waitKey_ = true;
};

// ---------------------------------------------------------------- Permukaan sentuh + keyboard

enum { KEY_HOME = 3, KEY_BACK = 4, KEY_UP = 19, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_VOLUP = 24, KEY_VOLDOWN, KEY_POWER = 26,
       KEY_TAB = 61, KEY_ENTER = 66, KEY_DEL = 67, KEY_ESC = 111, KEY_FWDDEL = 112, KEY_MUTE = 164, KEY_RECENTS = 187 };

@interface IDScreenView : UIView <UIKeyInput>
@property (nonatomic, readonly) AVSampleBufferDisplayLayer *video;
@property (nonatomic) CGSize videoSize;
@property (nonatomic) std::shared_ptr<ScrcpySession> session;
@end

@implementation IDScreenView {
    NSMapTable<UITouch *, NSNumber *> *_ids;
}
@synthesize autocorrectionType, autocapitalizationType, spellCheckingType, smartQuotesType, smartDashesType;

- (instancetype)initWithFrame:(CGRect)f {
    self = [super initWithFrame:f];
    self.multipleTouchEnabled = YES;
    self.clipsToBounds = YES;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Layar Android";
    self.accessibilityTraits = UIAccessibilityTraitAllowsDirectInteraction;
    self.autocorrectionType = UITextAutocorrectionTypeNo;
    self.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.spellCheckingType = UITextSpellCheckingTypeNo;
    self.smartQuotesType = UITextSmartQuotesTypeNo;
    self.smartDashesType = UITextSmartDashesTypeNo;
    _video = [AVSampleBufferDisplayLayer layer];
    _video.videoGravity = AVLayerVideoGravityResize;
    [self.layer addSublayer:_video];
    _ids = [NSMapTable strongToStrongObjectsMapTable];
    UIPanGestureRecognizer *wheel = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(wheel:)];
    wheel.allowedScrollTypesMask = UIScrollTypeMaskAll;  // roda mouse / trackpad
    wheel.allowedTouchTypes = @[];
    [self addGestureRecognizer:wheel];
    return self;
}

- (CGRect)videoRect {
    return _videoSize.width ? AVMakeRectWithAspectRatioInsideRect(_videoSize, self.bounds) : CGRectZero;
}
- (void)setVideoSize:(CGSize)s { _videoSize = s; [self setNeedsLayout]; }
- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _video.frame = self.videoRect;
    [CATransaction commit];
}
- (CGPoint)toVideo:(CGPoint)p {
    CGRect r = self.videoRect;
    return CGPointMake((p.x - r.origin.x) / r.size.width * _videoSize.width, (p.y - r.origin.y) / r.size.height * _videoSize.height);
}

- (void)send:(NSSet<UITouch *> *)touches action:(Touch)action {
    if (!_session || !_videoSize.width) return;
    for (UITouch *t in touches) {
        NSNumber *n = [_ids objectForKey:t];
        if (action == Touch::Down) {
            // Id terkecil yang bebas, seperti yang dilakukan layar sentuh sungguhan.
            NSArray *used = _ids.objectEnumerator.allObjects;
            NSInteger i = 0;
            while ([used containsObject:@(i)]) i++;
            if (i > 9) continue;
            n = @(i);
            [_ids setObject:n forKey:t];
        }
        if (!n) continue;
        CGPoint p = [self toVideo:[t locationInView:self]];
        _session->touch(action, n.integerValue, (int)p.x, (int)p.y);
        if (action == Touch::Up) [_ids removeObjectForKey:t];
    }
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:t action:Touch::Down]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:t action:Touch::Move]; }
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:t action:Touch::Up]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:t action:Touch::Up]; }

- (void)wheel:(UIPanGestureRecognizer *)g {
    if (!_session || g.state != UIGestureRecognizerStateChanged) return;
    CGPoint d = [g translationInView:self], p = [self toVideo:[g locationInView:self]];
    [g setTranslation:CGPointZero inView:self];
    _session->scroll((int)p.x, (int)p.y, d.x / 40, d.y / 40);
}

- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)hasText { return YES; }
- (void)insertText:(NSString *)t {
    if (!_session) return;
    if ([t isEqual:@"\n"]) _session->key(KEY_ENTER);
    else if ([t isEqual:@"\t"]) _session->key(KEY_TAB);
    else _session->text(t.UTF8String ?: "");
}
- (void)deleteBackward { if (_session) _session->key(KEY_DEL); }

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)e {
    NSMutableSet *rest = [NSMutableSet new];
    for (UIPress *p in presses) {
        int k = 0;
        switch (p.key.keyCode) {
            case UIKeyboardHIDUsageKeyboardUpArrow: k = KEY_UP; break;
            case UIKeyboardHIDUsageKeyboardDownArrow: k = KEY_DOWN; break;
            case UIKeyboardHIDUsageKeyboardLeftArrow: k = KEY_LEFT; break;
            case UIKeyboardHIDUsageKeyboardRightArrow: k = KEY_RIGHT; break;
            case UIKeyboardHIDUsageKeyboardEscape: k = KEY_BACK; break;
            case UIKeyboardHIDUsageKeyboardDeleteForward: k = KEY_FWDDEL; break;
            default: break;
        }
        if (k && _session) _session->key(k);
        else [rest addObject:p];
    }
    if (rest.count) [super pressesBegan:rest withEvent:e];
}
@end

// ---------------------------------------------------------------- Pengendali

@interface IDPlayerController ()
@end

@implementation IDPlayerController {
    BOOL _newDisplay, _started, _hiddenBar, _displayOff, _closed;
    NSString *_app, *_title;
    IDScreenView *_screen;
    UIVisualEffectView *_bar, *_handle;
    UIStackView *_buttons, *_status;
    UIActivityIndicatorView *_spin;
    UILabel *_message;
    UIButton *_retry, *_more, *_keyboard;
    std::shared_ptr<ScrcpySession> _session;
    std::shared_ptr<AudioOut> _audio;
    dispatch_queue_t _queue;
    NSInteger _run;
    CGFloat _kbHeight;
    CGSize _sentSize;
    int _resizeTries;
}

- (instancetype)initWithNewDisplay:(BOOL)nd app:(NSString *)package title:(NSString *)title {
    self = [super init];
    _newDisplay = nd;
    _app = [package copy];
    _title = [title copy];
    _queue = dispatch_queue_create("idedroid.session", DISPATCH_QUEUE_SERIAL);
    self.modalPresentationStyle = UIModalPresentationFullScreen;
    return self;
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
// Geser dari tepi pertama kali untuk Android, kedua kali untuk iOS.
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeAll; }

- (UIButton *)barButton:(NSString *)symbol label:(NSString *)label action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium];
    [b setImage:[UIImage systemImageNamed:symbol withConfiguration:c] forState:UIControlStateNormal];
    b.accessibilityLabel = label;
    b.tintColor = UIColor.whiteColor;
    if (sel) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _screen = [IDScreenView new];
    [self.view addSubview:_screen];

    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spin.color = UIColor.whiteColor;
    [_spin startAnimating];
    _message = IDLabel(@"", UIFontTextStyleBody, UIFontWeightMedium);
    _message.textColor = UIColor.whiteColor;
    _message.textAlignment = NSTextAlignmentCenter;
    _retry = IDFilledButton(@"Coba lagi", @"arrow.clockwise");
    [_retry addTarget:self action:@selector(begin) forControlEvents:UIControlEventTouchUpInside];
    _status = [[UIStackView alloc] initWithArrangedSubviews:@[_spin, _message, _retry]];
    _status.axis = UILayoutConstraintAxisVertical;
    _status.alignment = UIStackViewAlignmentCenter;
    _status.spacing = 18;
    _status.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_status];
    [NSLayoutConstraint activateConstraints:@[
        [_status.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_status.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_status.widthAnchor constraintLessThanOrEqualToConstant:320],
        [_status.widthAnchor constraintLessThanOrEqualToAnchor:self.view.widthAnchor constant:-48],
    ]];

    _bar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    _keyboard = [self barButton:@"keyboard" label:@"Keyboard" action:@selector(toggleKeyboard)];
    _more = [self barButton:@"ellipsis.circle" label:@"Lainnya" action:nil];
    _more.showsMenuAsPrimaryAction = YES;
    _buttons = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self barButton:@"square.grid.2x2" label:@"Kembali ke launcher" action:@selector(close)],
        [self barButton:@"chevron.backward" label:@"Kembali" action:@selector(tapBack)],
        [self barButton:@"circle" label:@"Beranda Android" action:@selector(tapHome)],
        [self barButton:@"square" label:@"Aplikasi terbaru" action:@selector(tapRecents)],
        _keyboard, _more]];
    _buttons.distribution = UIStackViewDistributionFillEqually;
    [_bar.contentView addSubview:_buttons];
    [self.view addSubview:_bar];

    _handle = [[UIVisualEffectView alloc] initWithEffect:_bar.effect];
    _handle.layer.cornerRadius = 24;
    _handle.clipsToBounds = YES;
    _handle.hidden = YES;
    UIButton *show = [self barButton:@"ellipsis" label:@"Tampilkan kontrol" action:@selector(toggleBar)];
    show.frame = CGRectMake(0, 0, 48, 48);
    [_handle.contentView addSubview:show];
    [_handle addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragHandle:)]];
    [self.view addSubview:_handle];

    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(keyboardMoved:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(linkChanged) name:IDLinkChanged object:nil];
    [nc addObserver:self selector:@selector(background) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [self rebuildMenu];
}

- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    if (!_started) { _started = YES; [self begin]; }
}

- (void)viewWillDisappear:(BOOL)a {
    [super viewWillDisappear:a];
    if (self.isBeingDismissed) UIApplication.sharedApplication.idleTimerDisabled = NO;
}

// ---- Tata letak

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    UIEdgeInsets s = self.view.safeAreaInsets;
    BOOL side = b.size.width > b.size.height && b.size.height < 500 && !_kbHeight;  // iPhone lanskap: bar di kanan
    CGFloat t = 48;
    CGRect area = UIEdgeInsetsInsetRect(b, UIEdgeInsetsMake(s.top, s.left, 0, s.right));
    CGFloat bottom = _kbHeight ? _kbHeight : MAX(s.bottom - 14, 0);
    if (_hiddenBar) bottom = _kbHeight;
    if (side) {
        area.size.height = b.size.height;
        area.origin.y = 0;
        CGFloat w = _hiddenBar ? 0 : t;
        _bar.frame = CGRectMake(CGRectGetMaxX(area) - t, 0, t + s.right, b.size.height);
        _buttons.axis = UILayoutConstraintAxisVertical;
        _buttons.frame = CGRectMake(0, 8, t, b.size.height - 16);
        area.size.width -= w;
    } else {
        CGFloat h = _hiddenBar ? 0 : t;
        area.size.height = b.size.height - s.top - bottom - h;
        _bar.frame = CGRectMake(0, b.size.height - bottom - t, b.size.width, t + bottom);
        _buttons.axis = UILayoutConstraintAxisHorizontal;
        _buttons.frame = CGRectMake(s.left + 8, 0, b.size.width - s.left - s.right - 16, t);
    }
    _screen.frame = area;
    if (CGRectIsEmpty(_handle.frame) || !CGRectContainsRect(CGRectInset(b, 0, 0), _handle.frame))
        _handle.frame = CGRectMake(b.size.width - s.right - 60, b.size.height - s.bottom - 120, 48, 48);
    [self resizeSoon];
}

- (void)viewWillTransitionToSize:(CGSize)z withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
    [super viewWillTransitionToSize:z withTransitionCoordinator:c];
    _handle.frame = CGRectZero;
}

// Ukuran layar virtual: mengikuti area yang tersedia, 1 dp Android = 1 pt iPhone.
- (CGSize)displaySizeWithDpi:(int *)dpi {
    static const CGFloat limits[] = {1080, 1600, 2400};
    CGSize a = _screen.bounds.size;
    CGFloat k = MIN(self.view.window.screen.nativeScale ?: 2, limits[IDSession.quality] / MAX(MAX(a.width, a.height), 1));
    if (dpi) *dpi = (int)lround(160 * k);
    return CGSizeMake(floor(a.width * k / 8) * 8, floor(a.height * k / 8) * 8);  // encoder menyukai kelipatan 8
}

- (void)resizeSoon {
    if (!_newDisplay) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(resizeNow) object:nil];
    [self performSelector:@selector(resizeNow) withObject:nil afterDelay:0.25];
}
- (void)resizeNow {
    CGSize z = [self displaySizeWithDpi:NULL];
    if (!_session || !_sentSize.width || z.width < 64 || z.height < 64 || CGSizeEqualToSize(z, _sentSize)) return;
    _sentSize = z;
    _resizeTries = 0;
    _session->resizeDisplay((int)z.width, (int)z.height);
    [self checkSizeLater];
}

// Permintaan ukuran bisa hilang bila tiba saat Android masih menyiapkan layarnya; minta lagi, paling banyak tiga kali.
- (void)checkSizeLater {
    if (!_newDisplay) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkSize) object:nil];
    [self performSelector:@selector(checkSize) withObject:nil afterDelay:2];
}
- (void)checkSize {
    if (!_session || !_screen.videoSize.width || CGSizeEqualToSize(_screen.videoSize, _sentSize) || _resizeTries >= 3) return;
    _resizeTries++;
    _session->resizeDisplay((int)_sentSize.width, (int)_sentSize.height);
    [self checkSizeLater];
}

// ---- Sesi

- (void)showMessage:(NSString *)m busy:(BOOL)busy {
    _status.hidden = !m;
    _message.text = m;
    _retry.hidden = busy;
    busy ? [_spin startAnimating] : [_spin stopAnimating];
}

- (void)endSession {
    _run++;
    _screen.session = nullptr;
    auto s = _session;
    if (s) s->cancel();
    auto a = _audio;
    _session = nullptr;
    _audio = nullptr;
    if (s) dispatch_async(_queue, ^{ s->stop(); (void)a; });  // audio dilepas setelah thread penulisnya berhenti
}

- (void)begin {
    [self endSession];
    auto conn = IDLink.shared.connection;
    if (!conn) {
        [self showMessage:@"Menyambungkan ke Android…" busy:YES];
        if (IDLink.shared.state == IDLinkOffline) [IDLink.shared connect];
        return;  // dilanjutkan oleh linkChanged
    }
    [self showMessage:_title.length ? [NSString stringWithFormat:@"Membuka %@…", _title] : @"Membuka layar Android…" busy:YES];
    [self.view layoutIfNeeded];

    static const int rates[] = {2500000, 8000000, 20000000};
    ScrcpyConfig cfg;
    cfg.newDisplay = _newDisplay;
    CGSize z = [self displaySizeWithDpi:&cfg.dpi];
    cfg.width = (int)z.width;
    cfg.height = (int)z.height;
    _sentSize = z;
    _resizeTries = 0;
    cfg.maxSize = IDSession.quality == 0 ? 1080 : IDSession.quality == 1 ? 1600 : 0;
    cfg.bitRate = rates[IDSession.quality];
    cfg.maxFps = (int)IDSession.fps;
    cfg.audio = IDSession.audio && IDStore.shared.current.sdk >= 30;
    cfg.screenOff = IDSession.screenOff && !_newDisplay;
    cfg.lockOnClose = IDSession.lockOnClose && !_newDisplay;
    _displayOff = cfg.screenOff;

    NSInteger run = _run;
    __weak IDPlayerController *w = self;
    auto onMain = [w, run](void (^b)(IDPlayerController *)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            IDPlayerController *s = w;
            if (s && s->_run == run) b(s);
        });
    };
    auto video = std::make_shared<VideoOut>(_screen.video);
    auto audio = cfg.audio ? std::make_shared<AudioOut>() : nullptr;
    [_screen.video flushAndRemoveImage];

    ScrcpyCallbacks cb;
    cb.onVideoSize = [onMain](int a, int b) { onMain(^(IDPlayerController *s) { s->_screen.videoSize = CGSizeMake(a, b); [s checkSizeLater]; }); };
    auto first = std::make_shared<bool>(true);
    cb.onVideo = [video, onMain, first](const uint8_t *d, size_t n, bool config, bool key) {
        @autoreleasepool { video->feed(d, n, config, key); }
        if (!config && *first) { *first = false; onMain(^(IDPlayerController *s) { [s showMessage:nil busy:NO]; }); }
    };
    if (audio) cb.onAudio = [audio](const int16_t *p, size_t f) { audio->ring.write(p, f); };
    cb.onClipboard = [onMain](const std::string &t) {
        NSString *s = IDString(t);
        onMain(^(IDPlayerController *) { UIPasteboard.generalPasteboard.string = s; });
    };
    cb.onEnd = [onMain](const std::string &r) {
        NSString *m = IDString(r);
        onMain(^(IDPlayerController *s) { [s ended:m]; });
    };
    auto session = std::make_shared<ScrcpySession>(conn, cfg, cb);
    std::weak_ptr<ScrcpySession> ws = session;
    video->needKeyframe = [ws] { if (auto s = ws.lock()) s->resetVideo(); };
    _session = session;
    _audio = audio;
    NSString *app = _app;
    dispatch_async(_queue, ^{
        try {
            session->start(IDServerJar());
            if (app) session->startApp(app.UTF8String);
            if (audio) audio->start();
            onMain(^(IDPlayerController *s) { s->_screen.session = session; [s resizeNow]; });
        } catch (Error &e) {
            NSString *m = IDString(e.what());
            onMain(^(IDPlayerController *s) { [s ended:m]; });
        }
    });
}

- (void)ended:(NSString *)reason {
    [self endSession];
    if (!IDLink.shared.connection) [self showMessage:@"Koneksi terputus. Menyambungkan lagi…" busy:YES];
    else [self showMessage:reason busy:NO];
}

- (void)linkChanged {
    if (_session || _closed || _status.hidden || !_started) return;
    switch (IDLink.shared.state) {
        case IDLinkOnline: if (_retry.hidden) [self begin]; break;
        case IDLinkApproval: [self showMessage:@"Tekan \"Izinkan\" di layar Android" busy:YES]; break;
        case IDLinkConnecting: [self showMessage:@"Menyambungkan ke Android…" busy:YES]; break;
        case IDLinkOffline: [self showMessage:IDLink.shared.error ?: @"Android tidak terhubung" busy:NO]; break;
    }
}

- (void)background {
    // iOS membekukan app; tutup rapi supaya layar Android pulih. Dibuka lagi oleh linkChanged setelah tersambung.
    [self endSession];
    [self showMessage:@"Menyambungkan ke Android…" busy:YES];
}

- (void)close {
    _closed = YES;
    [self endSession];
    [self dismissViewControllerAnimated:YES completion:nil];
}

// ---- Kontrol

- (void)press:(int)k { if (_screen.session) _screen.session->key(k); }
- (void)tapBack { if (_screen.session) _screen.session->backOrScreenOn(); }
- (void)tapHome { [self press:KEY_HOME]; }
- (void)tapRecents { [self press:KEY_RECENTS]; }

- (void)toggleKeyboard {
    if (_screen.isFirstResponder) [_screen resignFirstResponder];
    else [_screen becomeFirstResponder];
}
- (void)keyboardMoved:(NSNotification *)n {
    CGRect f = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    _kbHeight = MAX(0, CGRectGetMaxY(self.view.bounds) - f.origin.y);
    [self.view setNeedsLayout];
    [UIView animateWithDuration:[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)toggleBar {
    _hiddenBar = !_hiddenBar;
    _handle.hidden = !_hiddenBar;
    [self.view setNeedsLayout];
    [UIView animateWithDuration:0.2 animations:^{
        self->_bar.alpha = self->_hiddenBar ? 0 : 1;
        [self.view layoutIfNeeded];
    }];
}
- (void)dragHandle:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:self.view];
    [g setTranslation:CGPointZero inView:self.view];
    CGRect in = CGRectInset(UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets), 28, 28);
    _handle.center = CGPointMake(MAX(CGRectGetMinX(in), MIN(CGRectGetMaxX(in), _handle.center.x + d.x)),
                                 MAX(CGRectGetMinY(in), MIN(CGRectGetMaxY(in), _handle.center.y + d.y)));
}

- (void)rebuildMenu {
    __weak IDPlayerController *w = self;
    auto item = [w](NSString *t, NSString *sym, void (^run)(IDPlayerController *, ScrcpySession *)) {
        return [UIAction actionWithTitle:t image:[UIImage systemImageNamed:sym] identifier:nil handler:^(UIAction *a) {
            IDPlayerController *s = w;
            auto ses = s ? s->_screen.session : nullptr;
            if (ses) run(s, ses.get());
        }];
    };
    auto group = [](NSArray *a) { return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:a]; };
    NSMutableArray *display = [NSMutableArray new];
    if (!_newDisplay) {
        [display addObject:item(@"Panel notifikasi", @"bell", ^(IDPlayerController *, ScrcpySession *x) { x->expandNotifications(); })];
        [display addObject:item(@"Setelan cepat", @"slider.horizontal.3", ^(IDPlayerController *, ScrcpySession *x) { x->expandSettings(); })];
        [display addObject:item(_displayOff ? @"Nyalakan layar Android" : @"Padamkan layar Android", _displayOff ? @"sun.max" : @"moon",
                                ^(IDPlayerController *s, ScrcpySession *x) {
            s->_displayOff = !s->_displayOff;
            x->setDisplayPower(!s->_displayOff);
            [s rebuildMenu];
        })];
        [display addObject:item(@"Putar layar", @"rotate.right", ^(IDPlayerController *, ScrcpySession *x) { x->rotate(); })];
    }
    [display addObject:[UIAction actionWithTitle:@"Sembunyikan bar" image:[UIImage systemImageNamed:@"rectangle.bottomthird.inset.fill"]
                                      identifier:nil handler:^(UIAction *a) { [w toggleBar]; }]];
    _more.menu = [UIMenu menuWithTitle:@"" children:@[
        group(@[
            item(@"Volume naik", @"speaker.wave.3", ^(IDPlayerController *, ScrcpySession *x) { x->key(KEY_VOLUP); }),
            item(@"Volume turun", @"speaker.wave.1", ^(IDPlayerController *, ScrcpySession *x) { x->key(KEY_VOLDOWN); }),
        ]),
        group(@[
            item(@"Tempel dari iPhone", @"doc.on.clipboard", ^(IDPlayerController *, ScrcpySession *x) {
                NSString *t = UIPasteboard.generalPasteboard.string;
                if (t.length) x->setClipboard(t.UTF8String ?: "", true);
            }),
            item(@"Salin dari Android", @"doc.on.doc", ^(IDPlayerController *, ScrcpySession *x) { x->copy(); }),
        ]),
        group(display),
    ]];
}
@end
