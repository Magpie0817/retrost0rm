// convert picture|gif|video|audio IN OUT : makes a file from the Mac's messages one that iOS 6 can open, see message_copy.py.
//
// iOS 6 knows JPEG, but not HEIC or WebP, and H.264 with 8 bits, but not HEVC. It also has no idea of colours outside of sRGB.
// So that nothing old has to deal with files from strangers, pictures are always made anew.
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// In points. The screen of the iPhone 7 has 750 x 1334, and iOS 6 keeps all pictures of a GIF in memory at once.
enum { LARGEST = 2048, LONGEST = 4096, NARROW = 640, GIF_LARGEST = 320, GIF_MOST = 50 };
enum { STUCK = 120 };    // seconds without any progress

// One picture of the file: upright, not larger than that, with the colours of old screens and on white.
static CGImageRef drawn(CGImageSourceRef source, size_t index, size_t largest) {
    NSDictionary *how = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                          (id)kCGImageSourceThumbnailMaxPixelSize: @(largest)};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, index, (__bridge CFDictionaryRef)how);
    if (!image) return NULL;
    CGRect all = CGRectMake(0, 0, CGImageGetWidth(image), CGImageGetHeight(image));
    CGContextRef canvas = CGBitmapContextCreate(NULL, all.size.width, all.size.height, 8, 0, CGColorSpaceCreateWithName(kCGColorSpaceSRGB),
                                                (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    if (!canvas) return NULL;
    CGContextSetRGBFillColor(canvas, 1, 1, 1, 1);
    CGContextFillRect(canvas, all);
    CGContextDrawImage(canvas, all, image);
    CGImageRelease(image);
    CGImageRef result = CGBitmapContextCreateImage(canvas);
    CGContextRelease(canvas);
    return result;
}

static BOOL picture(NSURL *in, NSURL *out) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)in, NULL);
    if (!source || !CGImageSourceGetCount(source)) return NO;
    size_t index = CGImageSourceGetPrimaryImageIndex(source);
    CGImageRef image = drawn(source, index, LARGEST);
    if (image && MIN(CGImageGetWidth(image), CGImageGetHeight(image)) < NARROW)
        image = drawn(source, index, LONGEST);      // a screenshot of a whole page, for example, has to stay readable
    CGImageDestinationRef target = CGImageDestinationCreateWithURL((__bridge CFURLRef)out, CFSTR("public.jpeg"), 1, NULL);
    if (!image || !target) return NO;
    CGImageDestinationAddImage(target, image, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @0.85});
    return CGImageDestinationFinalize(target);
}

static BOOL gif(NSURL *in, NSURL *out) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)in, NULL);
    size_t count = source ? CGImageSourceGetCount(source) : 0, step = (count + GIF_MOST - 1) / GIF_MOST;
    if (!count) return NO;
    CGImageDestinationRef target = CGImageDestinationCreateWithURL((__bridge CFURLRef)out, CFSTR("com.compuserve.gif"), (count + step - 1) / step, NULL);
    if (!target) return NO;
    NSString *about = (id)kCGImagePropertyGIFDictionary, *delay = (id)kCGImagePropertyGIFDelayTime;
    CGImageDestinationSetProperties(target, (__bridge CFDictionaryRef)@{about: @{(id)kCGImagePropertyGIFLoopCount: @0}});
    for (size_t first = 0; first < count; first += step) {
        double time = 0;
        for (size_t index = first; index < MIN(first + step, count); index++) {
            NSDictionary *facts = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, index, NULL);
            time += [facts[about][delay] doubleValue];
        }
        CGImageRef image = drawn(source, first, GIF_LARGEST);
        if (!image) return NO;
        CGImageDestinationAddImage(target, image, (__bridge CFDictionaryRef)@{about: @{delay: @(time)}});
        CGImageRelease(image);
    }
    return CGImageDestinationFinalize(target);
}

static BOOL allowed(NSArray<AVAssetTrack *> *tracks, NSArray<NSString *> *codecs) {
    for (AVAssetTrack *track in tracks)
        for (id format in track.formatDescriptions) {
            FourCharCode code = CFSwapInt32HostToBig(CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)format));
            NSString *name = [[NSString alloc] initWithBytes:&code length:4 encoding:NSMacOSRomanStringEncoding];
            if (![codecs containsObject:name]) return NO;
        }
    return YES;
}

static BOOL export(AVAsset *asset, NSURL *out, NSString *preset, AVFileType type) {
    AVAssetExportSession *session = [AVAssetExportSession exportSessionWithAsset:asset presetName:preset];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    if (!session) return NO;
    [NSFileManager.defaultManager removeItemAtURL:out error:nil];
    session.outputURL = out;
    session.outputFileType = type;
    session.shouldOptimizeForNetworkUse = YES;
    session.metadata = @[];     // it can hold the place where a video was made
    [session exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    // With a file that isn't complete, macOS sometimes never comes to an end.
    float progress = 0;
    for (int still = 0; dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));) {
        still = session.progress > progress ? 0 : still + 1;
        progress = session.progress;
        if (still == STUCK) return NO;
    }
    return session.status == AVAssetExportSessionStatusCompleted;
}

static BOOL video(NSURL *in, NSURL *out) {
    AVAsset *asset = [AVURLAsset URLAssetWithURL:in options:nil];
    NSArray<AVAssetTrack *> *pictures = [asset tracksWithMediaType:AVMediaTypeVideo];
    if (!pictures.count) return NO;
    CGSize size = pictures[0].naturalSize;
    // What iOS 6 can play stays as it is, but gets a new container.
    if (pictures.count == 1 && fmax(size.width, size.height) <= 1920 && fmin(size.width, size.height) <= 1088 && allowed(pictures, @[@"avc1"])
        && allowed([asset tracksWithMediaType:AVMediaTypeAudio], @[@"aac ", @"lpcm", @"alac"])
        && export(asset, out, AVAssetExportPresetPassthrough, AVFileTypeQuickTimeMovie)) return YES;
    return export(asset, out, AVAssetExportPreset1280x720, AVFileTypeQuickTimeMovie);
}

static BOOL audio(NSURL *in, NSURL *out) {
    return export([AVURLAsset URLAssetWithURL:in options:nil], out, AVAssetExportPresetAppleM4A, AVFileTypeAppleM4A);
}

int main(int count, char **words) {
    @autoreleasepool {
        if (count != 4) return 1;
        NSURL *in = [NSURL fileURLWithPath:@(words[2])], *out = [NSURL fileURLWithPath:@(words[3])];
        NSString *kind = @(words[1]);
        return !([kind isEqual:@"picture"] ? picture(in, out) : [kind isEqual:@"gif"] ? gif(in, out)
                 : [kind isEqual:@"video"] ? video(in, out) : [kind isEqual:@"audio"] && audio(in, out));
    }
}
