// Hanya untuk build di Linux: clang di sana tidak membawa compiler-rt iOS yang menyediakan dukungan @available.
#import <Foundation/Foundation.h>
extern "C" int32_t __isPlatformVersionAtLeast(uint32_t, uint32_t major, uint32_t minor, uint32_t patch) {
    return [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:{(NSInteger)major, (NSInteger)minor, (NSInteger)patch}];
}
