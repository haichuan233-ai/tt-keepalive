#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

// 后台保活最长时间（秒）：
// 0 = 只要不从后台划掉就一直保活；如果怕忘关掉电，可以改成 1800（30分钟）
#define MAX_BG_SECONDS 0

static AVAudioPlayer *g_silentPlayer = nil;
static dispatch_block_t g_stopBlock = nil;

static NSData *createSilentWavData(void) {
    uint32_t sampleRate = 8000;
    uint16_t channels = 1;
    uint16_t bitsPerSample = 16;
    uint32_t dataSize = sampleRate * channels * (bitsPerSample / 8);
    uint32_t chunkSize = 36 + dataSize;
    uint32_t byteRate = sampleRate * channels * (bitsPerSample / 8);
    uint16_t blockAlign = channels * (bitsPerSample / 8);

    uint8_t header[44] = {
        'R','I','F','F',
        (uint8_t)(chunkSize & 0xff), (uint8_t)((chunkSize >> 8) & 0xff),
        (uint8_t)((chunkSize >> 16) & 0xff), (uint8_t)((chunkSize >> 24) & 0xff),
        'W','A','V','E',
        'f','m','t',' ',
        16, 0, 0, 0,
        1, 0,
        (uint8_t)(channels & 0xff), (uint8_t)((channels >> 8) & 0xff),
        (uint8_t)(sampleRate & 0xff), (uint8_t)((sampleRate >> 8) & 0xff),
        (uint8_t)((sampleRate >> 16) & 0xff), (uint8_t)((sampleRate >> 24) & 0xff),
        (uint8_t)(byteRate & 0xff), (uint8_t)((byteRate >> 8) & 0xff),
        (uint8_t)((byteRate >> 16) & 0xff), (uint8_t)((byteRate >> 24) & 0xff),
        (uint8_t)(blockAlign & 0xff), (uint8_t)((blockAlign >> 8) & 0xff),
        (uint8_t)(bitsPerSample & 0xff), (uint8_t)((bitsPerSample >> 8) & 0xff),
        'd','a','t','a',
        (uint8_t)(dataSize & 0xff), (uint8_t)((dataSize >> 8) & 0xff),
        (uint8_t)((dataSize >> 16) & 0xff), (uint8_t)((dataSize >> 24) & 0xff)
    };

    NSMutableData *wav = [NSMutableData dataWithBytes:header length:44];
    [wav increaseLengthBy:dataSize];
    return wav;
}

static void cancelScheduledStop(void) {
    if (g_stopBlock) {
        dispatch_block_cancel(g_stopBlock);
        g_stopBlock = nil;
    }
}

static void stopSilentKeepAlive(void) {
    cancelScheduledStop();
    if (g_silentPlayer && g_silentPlayer.isPlaying) {
        [g_silentPlayer stop];
    }
}

static void startSilentKeepAlive(void) {
    cancelScheduledStop();

    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:nil];
    [session setActive:YES error:nil];

    if (!g_silentPlayer) {
        NSData *wav = createSilentWavData();
        g_silentPlayer = [[AVAudioPlayer alloc] initWithData:wav error:nil];
        g_silentPlayer.numberOfLoops = -1;
        g_silentPlayer.volume = 0.01f;
        [g_silentPlayer prepareToPlay];
    }

    if (!g_silentPlayer.isPlaying) {
        [g_silentPlayer play];
    }

#if MAX_BG_SECONDS > 0
    g_stopBlock = dispatch_block_create(0, ^{
        stopSilentKeepAlive();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX_BG_SECONDS * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), g_stopBlock);
#endif
}

__attribute__((constructor))
static void initKeepAlive(void) {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

    [nc addObserverForName:UIApplicationWillResignActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        UIBackgroundTaskIdentifier __block task = UIBackgroundTaskInvalid;
        task = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
            if (task != UIBackgroundTaskInvalid) {
                [[UIApplication sharedApplication] endBackgroundTask:task];
                task = UIBackgroundTaskInvalid;
            }
        }];
        startSilentKeepAlive();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (task != UIBackgroundTaskInvalid) {
                [[UIApplication sharedApplication] endBackgroundTask:task];
                task = UIBackgroundTaskInvalid;
            }
        });
    }];

    [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        stopSilentKeepAlive();
    }];

    [nc addObserverForName:AVAudioSessionInterruptionNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        NSNumber *type = note.userInfo[AVAudioSessionInterruptionTypeKey];
        if (type && type.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded) {
            if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
                startSilentKeepAlive();
            }
        }
    }];
}
